import 'dart:convert';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../constants.dart';

/// Whether the TV's chip decodes video like this.
typedef VideoQuestion = ({String codec, int bits, int width, int height, int perSecond});

/// Everything the TV said yes to, in its own names for codecs.
class TvDecoders {
  const TvDecoders({required this.video, required this.sound});

  final Set<VideoQuestion> video;
  final Set<String> sound;
}

/// What a TV says about itself. Null means that it did not say.
class TvFacts {
  const TvFacts({this.platformVersion = '', this.panelWidth, this.hasHdr, this.hasHdr10Plus, this.decoders});

  TvFacts.of(Map<String, Object?> description, {this.decoders})
    : platformVersion = description['platformVersion'] as String? ?? '',
      panelWidth = description['panelWidth'] as int?,
      hasHdr = description['hasHdr'] as bool?,
      hasHdr10Plus = description['hasHdr10Plus'] as bool?;

  final String platformVersion;
  final int? panelWidth;
  final bool? hasHdr;
  final bool? hasHdr10Plus;
  final TvDecoders? decoders;

  /// Samsung's list says no to HDR where nobody filled it in, and then yes to HDR10+ all the same.
  bool get isWithoutHdr => hasHdr == false && hasHdr10Plus != true;
}

final _networkCounter = RegExp(r'^\s*(?:eth|wlan)\d+:\s*(\d+)', multiLine: true);

/// The bytes that came in over cable and Wi-Fi, from the table that the TV keeps in `/proc/net/dev`.
int? countReceived(String table) {
  final counters = _networkCounter.allMatches(table).map((match) => int.parse(match[1]!));
  return counters.isEmpty ? null : counters.reduce((a, b) => a + b);
}

/// The TV itself, reached through `tizen/App.cs`, because only the .NET side can ask it.
class TvDevice {
  const TvDevice();

  static const _channel = MethodChannel('client/device');
  static const _askingKey = 'asking_for_decoders';
  static const _answersKey = 'decoders';
  static const _maxTries = 2;

  /// Something every TV decodes, and something none does. A list that says otherwise means something else by it.
  static const _known = (codec: 'HEVC', bits: 8, width: 1920, height: 1080, perSecond: 30);
  static const _unknown = (codec: 'NONE', bits: 8, width: 1920, height: 1080, perSecond: 30);
  static const _knownSound = 'AAC';

  Future<Map<String, Object?>> describe() async =>
      (await _channel.invokeMapMethod<String, Object?>('describe')) ?? const {};

  /// What the screen shows right now. Null when the TV does not say, or calls it something new.
  Future<VideoRangeType?> getShownRange() async => switch (await _channel.invokeMethod<int>('shownRange')) {
    0 => VideoRangeType.sdr,
    1 => VideoRangeType.hdr10,
    2 => VideoRangeType.hlg,
    3 => VideoRangeType.hdr10Plus,
    _ => null,
  };

  /// Null when the TV has no list of its decoders, or one that cannot be read.
  ///
  /// How to read it is written down nowhere, so on some TV the question might end the app. After that has
  /// happened, such a TV is not asked again until its [software] changes.
  ///
  /// The answers are kept for as long as TV, app and questions stay the same. A TV gives the same ones at any time,
  /// also while it plays something, and noting that it is being asked takes it half a second.
  Future<TvDecoders?> askDecoders({
    required List<VideoQuestion> video,
    required List<String> sound,
    required KeyValueStore store,
    required String software,
  }) async {
    final allVideo = [_known, _unknown, ...video];
    final allSound = [_knownSound, _unknown.codec, ...sound];
    final questions = {
      'video': [
        for (final question in allVideo)
          [question.codec, question.bits, question.width, question.height, question.perSecond],
      ],
      'sound': allSound,
    };
    final occasion = '$software|$appVersion|${_sign(jsonEncode(questions))}';
    if (jsonDecode(store.read(_answersKey) ?? '{}') case {
      'occasion': final String last,
      'answers': final Map<String, Object?>? answers,
    } when last == occasion) {
      return _understand(answers, video: allVideo, sound: allSound);
    }

    final last = store.read(_askingKey)?.split('|');
    final tries = last?.first == software ? int.tryParse(last!.last) ?? 0 : 0;
    if (tries >= _maxTries) {
      return null;
    }

    await store.write(_askingKey, '$software|${tries + 1}');
    final answers = await _channel.invokeMapMethod<String, Object?>('decoders', questions);
    await Future.wait([
      store.write(_askingKey, null),
      store.write(_answersKey, jsonEncode({'occasion': occasion, 'answers': answers})),
    ]);
    return _understand(answers, video: allVideo, sound: allSound);
  }

  /// Tells one list of questions from another, also after a restart. [Object.hash] differs from one to the next.
  static int _sign(String text) => text.codeUnits.fold(0, (sum, unit) => (sum * 31 + unit) & 0x3fffffff);

  static TvDecoders? _understand(
    Map<String, Object?>? answers, {
    required List<VideoQuestion> video,
    required List<String> sound,
  }) {
    if (answers == null) {
      return null;
    }

    final decoders = TvDecoders(
      video: _acceptedOf(video, answers['video'] as List<Object?>?),
      sound: _acceptedOf(sound, answers['sound'] as List<Object?>?),
    );
    final knowsKnown = decoders.video.contains(_known) && decoders.sound.contains(_knownSound);
    final knowsUnknown = decoders.video.contains(_unknown) || decoders.sound.contains(_unknown.codec);
    return knowsKnown && !knowsUnknown ? decoders : null;
  }

  static Set<T> _acceptedOf<T>(List<T> questions, List<Object?>? answers) => {
    for (final (index, question) in questions.indexed)
      if (answers?.elementAtOrNull(index) == true) question,
  };
}
