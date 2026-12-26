import 'dart:convert';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../ports.dart';
import 'custom_quality.dart';
import 'planner.dart';
import 'quality.dart';
import 'size_guess.dart';
import 'stream_facts.dart';

/// Why something else comes than somebody chose.
enum QualityGap {
  /// The server does not convert for this person, so the file comes as it is.
  notAllowed,

  /// The server makes nothing of this file.
  impossible,

  /// The owner of the server has switched the codec off, so the next one comes that is not.
  codecSwitchedOff,

  /// This device does not play the codec in what a server sends.
  codecNotPlayed,

  /// There is no such codec in what servers send of channels.
  codecNotInChannels,

  /// So many lines take more bits than somebody allows, so the server makes fewer.
  fewerLines,

  /// The file has fewer lines than somebody allows.
  fileIsSmaller,

  /// The file has fewer bits than somebody allows.
  fileHasFewerBits,
}

/// What comes of one file.
typedef FileForecast = ({QualityForecast forecast, MediaSourceInfo file});

/// What comes of a quality that somebody chose for a title. Nothing has begun for that.
class QualityForecast {
  const QualityForecast({required this.delivery, this.facts, this.size, this.gaps = const {}});

  /// Of several files together. One converted picture makes it a conversion, and what is not the same of all of them is not
  /// said. Why something else comes is a matter of each file.
  factory QualityForecast.sumUp(List<FileForecast> all) {
    if (all case [(:final forecast, file: _)]) {
      return forecast;
    }

    final facts = [for (final (:forecast, file: _) in all) ?forecast.facts];
    final isCodecSame = {for (final it in facts) it.codec}.length == 1;
    final isSizeSame = {for (final it in facts) it.lines}.length == 1;
    final sizes = [for (final (:forecast, :file) in all) forecast.size ?? file.size];
    return QualityForecast(
      delivery: all.map((it) => it.forecast.delivery).reduce((most, other) => other.index > most.index ? other : most),
      facts: StreamFacts(
        codec: isCodecSame ? facts.first.codec : null,
        width: isSizeSame ? facts.first.width : null,
        height: isSizeSame ? facts.first.height : null,
      ),
      size: sizes.contains(null) ? null : sizes.nonNulls.fold<int>(0, (sum, size) => sum + size),
      gaps: {for (final (:forecast, file: _) in all) ...forecast.gaps},
    );
  }

  /// Whether the file comes as it is, with its picture in other packaging, or with a new picture.
  final Delivery delivery;

  /// Null where nobody can say before it plays, as of a channel. One of a file that comes as it is are its own.
  final StreamFacts? facts;

  /// How many bytes that is: about, unless the file comes as it is. Null where nobody knows.
  final int? size;
  final Set<QualityGap> gaps;

  bool get isAsItIs => delivery == Delivery.original;
}

/// The facts of a file as it is.
StreamFacts readFacts(MediaSourceInfo file) {
  final MediaStream(:codec, :width, :height) =
      file.videoStream ?? file.audioStreams.firstOrNull ?? const MediaStream({});
  return StreamFacts(codec: codec?.toLowerCase(), width: width, height: height, bitrate: file.bitrate);
}

/// Where what comes is not what somebody [wanted], beside what holds for whole devices and people. [facts] are those of a
/// new picture, or null where the one of the file stays.
Set<QualityGap> findGaps(Quality wanted, MediaSourceInfo file, {StreamFacts? facts}) {
  final (custom, video) = (wanted.custom, file.videoStream);
  final (most, bitrate) = (wanted.most, file.bitrate);
  final codec = custom?.codec;
  return {
    if (codec != null && facts?.codec != null && facts?.codec != codec) QualityGap.codecSwitchedOff,
    if (video != null && facts != null && _hasFewerLines(video, facts, most: custom?.width)) QualityGap.fewerLines,
    if (custom?.width case final int width when video != null && _isSmaller(video, width)) QualityGap.fileIsSmaller,
    if (most != null && bitrate != null && bitrate < most) QualityGap.fileHasFewerBits,
  };
}

/// Whether [facts] have clearly less than [video] could have on a screen that is [most] wide.
bool _hasFewerLines(MediaStream video, StreamFacts facts, {required int? most}) {
  final long = max(video.width ?? 0, video.height ?? 0);
  final short = min(video.width ?? 0, video.height ?? 0);
  final made = max(facts.width ?? 0, facts.height ?? 0);
  final scale = most == null || long == 0 ? 1 : [1, most / long, most * 9 / 16 / short].reduce(min);
  return made > 0 && made < long * scale * sameSizeShare;
}

bool _isSmaller(MediaStream video, int width) {
  final (long, short) = (max(video.width ?? 0, video.height ?? 0), min(video.width ?? 0, video.height ?? 0));
  return long > 0 && long < width * sameSizeShare && short < width * 9 / 16 * sameSizeShare;
}

/// Asks a server what it would make of titles, without having it begin. Its answers hold for as long as somebody looks at
/// a page, so each page has one of its own.
class QualityForecaster {
  QualityForecaster({required JellyfinClient client, required PlaybackPlanner planner, required FileReader files})
    : _client = client,
      _planner = planner,
      _files = files;

  final JellyfinClient _client;
  final PlaybackPlanner _planner;
  final FileReader _files;
  final _known = <(String, String?, int?, Quality), Future<QualityForecast>>{};
  final _switchedOff = <(String, String?), Future<Set<String>>>{};

  /// What comes of [quality] when [file] of [item] is watched from the server with the sound of the track with
  /// [audioIndex]. Null is for the one it begins with. Throws [ApiException] after [forecastLimit] at the latest, and asks
  /// again the next time then.
  Future<QualityForecast> ask(BaseItemDto item, MediaSourceInfo file, {required Quality quality, int? audioIndex}) {
    final sound = audioIndex ?? file.defaultAudioStreamIndex;
    return _keep(_known, (item.id!, file.id, sound, quality), () => _ask(item, file, quality, audioIndex: sound));
  }

  /// Which codecs that this device plays the owner of the server has switched off. [file] is any that somebody may have
  /// converted: the switches are the same for all. Nothing is known of them where that is a channel. Throws as [ask] does.
  Future<Set<String>> findSwitchedOff(BaseItemDto item, MediaSourceInfo file) =>
      _keep(_switchedOff, (item.id!, file.id), () => _findSwitchedOff(item, file));

  static Future<T> _keep<K, T>(Map<K, Future<T>> known, K key, Future<T> Function() ask) => known[key] ??= ask()
      .timeout(forecastLimit, onTimeout: () => throw const ServerUnreachable('No answer'))
      .onError((error, stack) {
        known.remove(key);
        Error.throwWithStackTrace(error!, stack);
      });

  Future<Set<String>> _findSwitchedOff(BaseItemDto item, MediaSourceInfo file) async {
    if (_isChannel(file) || !_planner.canConvertPicture) {
      return const {};
    }

    final asked = [...listCodecs(file).skip(1)];
    final made = await Future.wait([
      for (final codec in asked)
        _look(
          item,
          file,
          custom: CustomQuality(codec: codec),
          delivery: Delivery.converted,
        ),
    ]);
    return {
      for (final (index, (plan: _, :facts)) in made.indexed)
        if (facts?.codec != null && facts?.codec != asked[index]) asked[index],
    };
  }

  /// What there is to choose from for [file], the simplest first. Without one it is what files can come in.
  List<String> listCodecs([MediaSourceInfo? file]) => _planner.listCodecs(isLive: file != null && _isChannel(file));

  static bool _isChannel(MediaSourceInfo file) => file.isInfiniteStream ?? false;

  Future<QualityForecast> _ask(BaseItemDto item, MediaSourceInfo file, Quality quality, {int? audioIndex}) async {
    final (wanted, codec) = (quality.custom, quality.custom?.codec);
    final isKnown = codec == null || listCodecs(file).contains(codec);
    final custom = isKnown ? wanted : wanted?.withoutCodec();
    final possible = custom == null ? quality : Quality.custom(custom);
    final own = {if (!isKnown) _isChannel(file) ? QualityGap.codecNotInChannels : QualityGap.codecNotPlayed};
    if (_isChannel(file)) {
      // To know more, the server would have to tune in.
      return QualityForecast(
        delivery: Delivery.converted,
        facts: StreamFacts(codec: custom?.codec),
        gaps: own,
      );
    }

    final isMet = custom == null || custom.isMetBy(file);
    if (!_planner.canConvertPicture) {
      final isWanted = !isMet || (quality.most != null && (file.bitrate ?? 0) > quality.most!);
      return _describeFile(file, gaps: {...findGaps(possible, file), if (isWanted) QualityGap.notAllowed});
    }

    final (:plan, :facts) = await _look(
      item,
      file,
      custom: custom,
      delivery: isMet ? Delivery.original : Delivery.converted,
      most: quality.most,
      audioIndex: audioIndex,
    );
    final conversion = plan?.conversion;
    if (conversion == null) {
      return _describeFile(file, gaps: {...own, ...findGaps(possible, file), if (plan == null) QualityGap.impossible});
    }

    final PlannedConversion(:address, :isPictureKept) = conversion;
    final made = isPictureKept ? null : facts;
    final length = (file.runTimeTicks ?? item.runTimeTicks ?? 0).ticks;
    final size = guessSize(
      file,
      length: length,
      isPictureKept: isPictureKept,
      pictureRate: address.videoBitrate,
      soundRate: address.audioBitrate,
      promised: made,
    );
    return QualityForecast(
      delivery: isPictureKept ? Delivery.repackaged : Delivery.converted,
      // The server only says how many bits there are at most.
      facts: (isPictureKept ? readFacts(file) : facts)?.withBitrate(findRate(size, length) ?? made?.bitrate),
      size: size,
      gaps: {
        ...own,
        ...findGaps(possible, file, facts: made),
      },
    );
  }

  static QualityForecast _describeFile(MediaSourceInfo file, {required Set<QualityGap> gaps}) =>
      QualityForecast(delivery: Delivery.original, facts: readFacts(file), size: file.size, gaps: gaps);

  /// There is no plan where the server has nothing to offer.
  Future<({PlaybackPlan? plan, StreamFacts? facts})> _look(
    BaseItemDto item,
    MediaSourceInfo file, {
    required CustomQuality? custom,
    required Delivery delivery,
    int? most,
    int? audioIndex,
  }) async {
    final PlaybackPlan plan;
    try {
      plan = await _planner.look(
        PlaybackRequest(
          itemId: item.id!,
          source: file,
          audioIndex: audioIndex,
          subtitleIndex: null,
          maxBitrate: most ?? qualitySteps.first,
          delivery: delivery,
          custom: custom,
        ),
      );
    } on NoPlayableStream {
      return (plan: null, facts: null);
    }
    final conversion = plan.conversion;
    return (
      plan: plan,
      facts: conversion == null || conversion.isPictureKept
          ? null
          : await readVersions(conversion.versions, files: _files, authorization: _client.authorization),
    );
  }
}

/// What a server says that it would make at [versions]. Null when it does not say.
///
/// Where nothing was converted yet, two questions at once are too many for Jellyfin 12.4, which then fails at one of them.
/// So that one is asked again.
Future<StreamFacts?> readVersions(Uri versions, {required FileReader files, required String authorization}) async {
  Future<FilePart> read() => files.read(versions, authorization: authorization, start: 0, end: wholeFileLimit);
  final list = await read().onError<RequestRejected>((_, _) => read(), test: (error) => error.statusCode >= 500);
  return StreamFacts.read(utf8.decode(list.bytes, allowMalformed: true));
}
