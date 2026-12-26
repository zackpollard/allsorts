import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import '../../constants.dart';
import '../../dev/timing.dart';
import '../../picture_area.dart';
import 'player_calls.dart';
import 'video_hole.dart';

/// The player that a system has for all its apps, reached over a channel. The other end keeps the videos in turn, by
/// numbers, so the next one can be asked for while the last one still closes.
abstract class SystemPlayer implements VideoPlayer {
  SystemPlayer(this._logger, {required this.name, this.handsOutSubtitles = false}) {
    channel.setMethodCallHandler((call) async => _onCall(call));
    _shape.addListener(placePicture);
    _pictureSize.addListener(placePicture);
  }

  @protected
  static const channel = MethodChannel('client/video');

  final Logger _logger;

  /// What its makers call it.
  final String name;

  /// See [PlayerSession.readSubtitles].
  final bool handsOutSubtitles;
  final _pictureSize = ValueNotifier<Size?>(null);
  final _shape = ValueNotifier(PictureShape.fit);
  SystemPlayerSession? _session;
  int _count = 0;

  /// Null while there is no picture.
  ValueListenable<Size?> get pictureSize => _pictureSize;

  ValueListenable<PictureShape> get shape => _shape;

  @override
  void setPictureShape(PictureShape shape) => _shape.value = shape;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    mark(Moment.answered);
    _pictureSize.value = null;
    final session = _session = SystemPlayerSession._(
      this,
      ++_count,
      isGrowing: isGrowing,
      aspectRatio: picture?.aspectRatio,
    );
    await session._ask<void>('open', {
      'uri': '$uri',
      'agent': videoAgent,
      'isGrowing': isGrowing,
      'hasPicture': picture != null,
      'hasSound': hasSound,
      'isSoundAlone': isSoundAlone,
      'frameRate': picture?.frameRate,
      'mayScreenFollow': picture?.mayScreenFollow ?? false,
    });
    return session;
  }

  void _onCall(MethodCall call) {
    final about = call.arguments as Map<Object?, Object?>;
    if (about['id'] == _session?._id) {
      _session!._onEvent(call.method, about);
    }
  }

  void _show(SystemPlayerSession session, Size? picture) {
    if (session == _session) {
      _pictureSize.value = picture;
    }
  }

  /// Where in the window the app has room for the picture, in points of the display. Null until it says so.
  @protected
  Rect? get frame => _frame;
  Rect? _frame;

  /// See [VideoHole.onFrame].
  void moveTo(Rect frame) {
    _frame = frame;
    placePicture();
  }

  /// Puts the picture where the app leaves a hole for it, on a layer behind.
  @protected
  void placePicture();
}

/// The systems do not say what the screen shows, but what is in the video, what decodes it, and which kinds of HDR the
/// screen has. They make ordinary colours of what the screen does not have. The names are those of `Video.kt` and
/// `Video.swift`.
ShownRange? findShownRange(Map<Object?, Object?> facts) {
  if (facts['hasPicture'] != true) {
    return null;
  }

  final screen = {...?(facts['screen'] as List<Object?>?)?.cast<VideoRangeType>()};
  final range = switch (facts['colours']) {
    _ when facts['isDolbyVision'] == true && screen.contains(VideoRangeType.dovi) => VideoRangeType.dovi,
    'pq' || 'hlg' when screen.isEmpty => null,
    'hlg' when screen.contains(VideoRangeType.hlg) => VideoRangeType.hlg,
    'pq' || 'hlg' => VideoRangeType.hdr10,
    _ => VideoRangeType.sdr,
  };
  return (range: range ?? VideoRangeType.sdr, isConverted: range == null);
}

class SystemPlayerSession implements PlayerSession {
  SystemPlayerSession._(this._player, this._id, {required this.isGrowing, required this.aspectRatio});

  /// Longer than anyone waits for a jump. Whoever asked for it knows better when to give up.
  static const _seekTimeout = Duration(seconds: 45);

  /// How long after its start a video that is still being made is told to go to where it already began.
  static const _beginning = Duration(seconds: 2);

  final SystemPlayer _player;
  final int _id;

  /// See [VideoPlayer.open].
  final bool isGrowing;
  final double? aspectRatio;

  final _events = StreamController<PlayerEvent>.broadcast();
  final _calls = PlayerCalls();

  /// Who listens to which of the subtitles in the file.
  final _subtitles = <int, StreamController<List<InnerCue>>>{};

  /// Where it begins. The first jump goes there, because other players cannot begin in the middle.
  Duration? _start;
  bool _isPrepared = false;
  bool _hasPlayed = false;
  Size? _picture;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) async {
    final from = _start = start ?? Duration.zero;
    await _ask<void>('prepare', {'start': from.inMilliseconds}, isGrowing ? growingWaitLimit : defaultPrepareLimit);
    _isPrepared = true;
    _player._show(this, _picture);
    mark(Moment.opened);
  }

  @override
  Future<void> play() async {
    _hasPlayed = true;
    await _ask<void>('play');
    unawaited(markMoving(getPosition));
  }

  @override
  Future<void> pause() => _ask('pause');

  @override
  Future<void> seek(Duration position) async {
    final isThere = _start == position && (!_hasPlayed || (isGrowing && await getPosition() - position < _beginning));
    _start = null;
    if (!isThere) {
      await _ask<void>('seek', {'to': position.inMilliseconds}, _seekTimeout);
    }
  }

  @override
  Future<bool> selectAudio(int? Function(int count) find) async {
    final ordinal = find((await _ask<int>('countSounds'))!);
    return ordinal != null && (await _ask<bool>('chooseSound', {'ordinal': ordinal}))!;
  }

  @override
  Future<List<InnerTrack>> listSubtitles() async {
    if (!_player.handsOutSubtitles) {
      return const [];
    }

    try {
      final listed = await _ask<List<Object?>>('listSubtitles');
      return [
        for (final track in listed!.cast<Map<Object?, Object?>>())
          (
            kind: SubtitleKind.values.asNameMap()[track['kind']],
            language: track['language'] as String?,
            header: track['header'] as String?,
          ),
      ];
    } on PlayerException {
      return const [];
    }
  }

  @override
  Stream<List<InnerCue>> readSubtitles(int place) {
    late final StreamController<List<InnerCue>> cues;
    void tell(String what) {
      if (!_calls.isClosed) {
        _tell<void>(what, {'place': place}).ignore();
      }
    }

    return (cues = StreamController(
      onListen: () {
        _subtitles[place] = cues;
        tell('readSubtitles');
      },
      onCancel: () {
        // Somebody else may listen to the same ones by now.
        if (_subtitles[place] == cues) {
          _subtitles.remove(place);
          tell('leaveSubtitles');
        }
      },
    )).stream;
  }

  static InnerCue _readCue(Map<Object?, Object?> cue) {
    final start = Duration(microseconds: cue['start']! as int);
    return cue['isApart'] == true
        ? InnerCue.apart(start)
        : InnerCue(
            start: start,
            end: switch (cue['end']) {
              final int end => Duration(microseconds: end),
              _ => null,
            },
            text: cue['text'] as String? ?? '',
            picture: cue['picture'] as Uint8List?,
          );
  }

  @override
  Future<bool> setSpeed(double speed) async => (await _ask<bool>('setSpeed', {'speed': speed}))!;

  @override
  Future<Duration> getPosition() async => Duration(milliseconds: (await _ask<int>('getPosition'))!);

  @override
  Future<ShownRange?> getShownRange() async => findShownRange(await _describe() ?? const {});

  @override
  Future<PictureWork?> getPictureWork() async => switch (await _describe()) {
    {'hasPicture': true, 'isChip': final bool isChip} && final facts => (
      decoder: isChip ? PictureDecoder.graphicsChip : PictureDecoder.processor,
      name: facts['decoder'] as String?,
      dropped: facts['dropped'] as int?,
      screenRate: facts['screenRate'] as double?,
      tries: facts['tries'] as int?,
    ),
    _ => null,
  };

  @override
  Future<Arrival> getArrival() async => switch (await _describe()) {
    {'received': final int received, 'buffered': final int buffered} && final facts => Arrival(
      received: received,
      busy: switch (facts['busy']) {
        final int busy => Duration(milliseconds: busy),
        _ => null,
      },
      buffered: Duration(milliseconds: buffered),
    ),
    _ => const Arrival(),
  };

  @override
  Future<void> setBitrate(int bitrate) => _ask('setBitrate', {'bitrate': bitrate});

  @override
  Future<void> setVolume(double volume) => _ask('setVolume', {'volume': volume});

  /// What follows waits for this one, and nobody else has to.
  @override
  Future<void> close() async {
    if (_calls.isClosed) {
      return;
    }

    final end = _tell<Map<Object?, Object?>>('close');
    _calls.close();
    _player._show(this, null);
    unawaited(_events.close());
    unawaited(end.then(_logEnd).onError<PlatformException>((_, _) {}));
  }

  void _logEnd(Map<Object?, Object?>? end) {
    if (end case {'decoder': final String decoder, 'dropped': final int dropped}) {
      _player._logger.debug('${_player.name} decoded with $decoder, and left out $dropped pictures');
    }
  }

  void _onEvent(String name, Map<Object?, Object?> about) {
    if (_calls.isClosed) {
      return;
    }

    switch (about) {
      case {'place': final int place, 'cues': final List<Object?> cues}:
        _subtitles[place]?.add([...cues.cast<Map<Object?, Object?>>().map(_readCue)]);
      case {'width': final double width, 'height': final double height}:
        _picture = displaySize(Size(width, height), aspectRatio: aspectRatio);
        if (_isPrepared) {
          _player._show(this, _picture);
        }
      case {'reason': final String reason, 'isRefusal': final bool isRefusal}:
        final isDecoderLost = about['isDecoderLost'] == true;
        _events.add(PlayerFailed(withoutSecrets(reason), isRefusal: isRefusal, isDecoderLost: isDecoderLost));
      case {'reason': final String reason, 'wait': final int wait} when name == 'again':
        _player._logger.error('${_player.name} got no picture, and tries again in $wait ms', withoutSecrets(reason));
      case _ when name == 'ended':
        _events.add(const PlayerEnded());
    }
  }

  /// Null once this is closed.
  Future<Map<Object?, Object?>?> _describe() async {
    try {
      return await _ask('describe');
    } on PlayerException {
      return null;
    }
  }

  Future<T?> _tell<T>(String what, [Map<String, Object?> how = const {}]) =>
      SystemPlayer.channel.invokeMethod<T>(what, {'id': _id, ...how});

  /// Ends as soon as this is closed, whatever the player is busy with.
  Future<T?> _ask<T>(String what, [Map<String, Object?> how = const {}, Duration limit = defaultPrepareLimit]) async {
    try {
      return await _calls.run(() => _tell<T>(what, how).timeout(limit));
    } on PlatformException catch (error) {
      throw PlayerException(withoutSecrets('${error.message}'), isRefusal: error.code == 'refused');
    } on TimeoutException {
      throw const PlayerException('No answer from the player');
    }
  }
}
