import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import '../../constants.dart';
import '../../dev/timing.dart';
import '../../picture_area.dart';

/// The player of Google for Android, Media3, reached through `Videos.kt`. It keeps the videos in turn, so the next one can
/// be asked for while the last one still closes.
class AndroidPlayer with WidgetsBindingObserver implements VideoPlayer {
  AndroidPlayer(this._logger) {
    _channel.setMethodCallHandler((call) async => _onCall(call));
    WidgetsBinding.instance.addObserver(this);
    _shape.addListener(_place);
    _pictureSize.addListener(_place);
  }

  static const _channel = MethodChannel('client/video');

  final Logger _logger;
  final _pictureSize = ValueNotifier<Size?>(null);
  final _shape = ValueNotifier(PictureShape.fit);
  AndroidPlayerSession? _session;
  int _count = 0;

  /// Null while there is no picture.
  ValueListenable<Size?> get pictureSize => _pictureSize;

  ValueListenable<PictureShape> get shape => _shape;

  @override
  void setPictureShape(PictureShape shape) => _shape.value = shape;

  @override
  void rest() => _channel.invokeMethod<void>('rest').ignore();

  @override
  Future<PlayerSession> open(Uri uri, {bool isGrowing = false, ExpectedPicture? picture, bool hasSound = false}) async {
    mark(Moment.answered);
    _pictureSize.value = null;
    final session = _session = AndroidPlayerSession._(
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
      'frameRate': picture?.frameRate,
    });
    return session;
  }

  void _onCall(MethodCall call) {
    final about = call.arguments as Map<Object?, Object?>;
    if (about['id'] == _session?._id) {
      _session!._onEvent(call.method, about);
    }
  }

  void _show(AndroidPlayerSession session, Size? picture) {
    if (session == _session) {
      _pictureSize.value = picture;
    }
  }

  /// The layer with the picture lies where the app leaves a hole for it.
  void _place() {
    if (_pictureSize.value case final Size picture) {
      final screen = WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;
      final area = pictureArea(picture: picture, screen: screen, shape: _shape.value);
      final (left, top) = (area.left.round(), area.top.round());
      _channel.invokeMethod<void>('place', {
        'left': left,
        'top': top,
        'width': area.right.round() - left,
        'height': area.bottom.round() - top,
      }).ignore();
    }
  }

  @override
  void didChangeMetrics() => _place();
}

/// Android does not say what the screen shows, but what is in the video, what decodes it, and which kinds of HDR the
/// screen has. It makes ordinary colours of what the screen does not have. The names are those of `Video.kt`.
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

class AndroidPlayerSession implements PlayerSession {
  AndroidPlayerSession._(this._player, this._id, {required this.isGrowing, required this.aspectRatio}) {
    // Nobody may be waiting for this when it fails.
    _closing.future.ignore();
  }

  /// Longer than anyone waits for a jump. Whoever asked for it knows better when to give up.
  static const _seekTimeout = Duration(seconds: 45);

  /// How long after its start a video that is still being made is told to go to where it already began.
  static const _beginning = Duration(seconds: 2);

  final AndroidPlayer _player;
  final int _id;

  /// See [VideoPlayer.open].
  final bool isGrowing;
  final double? aspectRatio;

  final _events = StreamController<PlayerEvent>.broadcast();
  final _closing = Completer<Never>();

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
    ),
    _ => null,
  };

  @override
  Future<Arrival> getArrival() async => switch (await _describe()) {
    {'received': final int received, 'buffered': final int buffered} => Arrival(
      // Android says so where it does not count.
      received: received < 0 ? null : received,
      buffered: Duration(milliseconds: buffered),
    ),
    _ => const Arrival(),
  };

  @override
  Future<void> setVolume(double volume) => _ask('setVolume', {'volume': volume});

  /// What follows waits for this one, and nobody else has to.
  @override
  Future<void> close() async {
    if (_closing.isCompleted) {
      return;
    }

    final end = _tell<Map<Object?, Object?>>('close');
    _closing.completeError(const PlayerException('Closed'));
    _player._show(this, null);
    unawaited(_events.close());
    unawaited(end.then(_logEnd).onError<PlatformException>((_, _) {}));
  }

  void _logEnd(Map<Object?, Object?>? end) {
    if (end case {'decoder': final String decoder, 'dropped': final int dropped}) {
      _player._logger.debug('Media3 decoded with $decoder, and left out $dropped pictures');
    }
  }

  void _onEvent(String name, Map<Object?, Object?> about) {
    if (_closing.isCompleted) {
      return;
    }

    switch (about) {
      case {'width': final double width, 'height': final double height}:
        _picture = displaySize(Size(width, height), aspectRatio: aspectRatio);
        if (_isPrepared) {
          _player._show(this, _picture);
        }
      case {'reason': final String reason, 'isRefusal': final bool isRefusal}:
        _events.add(PlayerFailed(withoutSecrets(reason), isRefusal: isRefusal));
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
      AndroidPlayer._channel.invokeMethod<T>(what, {'id': _id, ...how});

  /// Ends as soon as this is closed, whatever the player is busy with.
  Future<T?> _ask<T>(String what, [Map<String, Object?> how = const {}, Duration limit = defaultPrepareLimit]) async {
    if (_closing.isCompleted) {
      return _closing.future;
    }

    try {
      return await Future.any([_tell<T>(what, how).timeout(limit), _closing.future]);
    } on PlatformException catch (error) {
      throw PlayerException(withoutSecrets('${error.message}'), isRefusal: error.code == 'refused');
    } on TimeoutException {
      throw const PlayerException('No answer from the player');
    }
  }
}
