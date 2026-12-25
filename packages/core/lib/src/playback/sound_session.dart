import 'dart:async';

import '../library/item_facts.dart';
import 'player.dart';

/// Plays the sound of a film that the server makes on the way and sends in one go, see [PlaybackPlan.isOneWay]. Nobody can
/// move around in that, so each jump asks for it anew, from the wanted place on.
class SoundSession implements PlayerSession {
  SoundSession({required Uri uri, required VideoPlayer player}) : _uri = uri, _player = player;

  final Uri _uri;
  final VideoPlayer _player;
  final _events = StreamController<PlayerEvent>.broadcast();
  PlayerSession? _inner;
  StreamSubscription<PlayerEvent>? _innerEvents;
  Future<void> _opening = Future.value();
  bool _isClosed = false;
  bool _isPlaying = false;
  double _speed = 1;
  double _volume = 1;

  /// Where the sound that is open begins, and how often it was opened.
  Duration _base = Duration.zero;
  int _openings = 0;

  /// Whether nothing of it was played yet.
  bool _isFresh = false;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) => _openAt(start ?? Duration.zero);

  @override
  Future<void> play() async {
    _isPlaying = true;
    _isFresh = false;
    await _inner?.play();
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    await _inner?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_isFresh && position == _base) {
      return;
    }

    try {
      await _openAt(position);
      if (_isPlaying) {
        await play();
      }
    } on PlayerException catch (error) {
      // What was open before is gone, so this is more than a jump that did not work out.
      _emit(PlayerFailed(error.reason));
      rethrow;
    }
  }

  @override
  Future<Duration> getPosition() async => _base + await _requireInner().getPosition();

  @override
  Future<bool> setSpeed(double speed) async {
    final isObeyed = await _requireInner().setSpeed(speed);
    _speed = isObeyed ? speed : 1;
    return isObeyed;
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    await _inner?.setVolume(volume);
  }

  /// There is only the one that was asked for.
  @override
  Future<bool> selectAudio(int? Function(int count) find) async => false;

  @override
  Future<ShownRange?> getShownRange() async => null;

  @override
  Future<PictureWork?> getPictureWork() async => null;

  /// It comes in one quality, and is asked for anew for another.
  @override
  Future<void> setBitrate(int bitrate) async {}

  @override
  Future<Arrival> getArrival() async => await _inner?.getArrival() ?? const Arrival();

  @override
  Future<void> close() async {
    _isClosed = true;
    await _inner?.close();
    await _opening;
    unawaited(_innerEvents?.cancel());
    unawaited(_events.close());
  }

  Future<void> _openAt(Duration start) {
    final opening = _replace(start);
    _opening = opening.onError<Exception>((_, _) {});
    return opening;
  }

  Future<void> _replace(Duration start) async {
    final old = _inner;
    _inner = null;
    unawaited(_innerEvents?.cancel());
    await old?.close();
    _requireOpen();
    // It is still being made, so a line that breaks cannot be taken up again where it was.
    final inner = _inner = await _player.open(_uriFrom(start), isGrowing: true, isSoundAlone: true);
    try {
      _requireOpen();
      _innerEvents = inner.events.listen(_onEvent);
      await inner.prepare();
    } on PlayerException {
      // One that never got anywhere cannot say where it is.
      _inner = null;
      await inner.close();
      rethrow;
    }

    if (_volume < 1) {
      await inner.setVolume(_volume);
    }
    if (_speed != 1) {
      await inner.setSpeed(_speed);
    }
    _base = start;
    _isFresh = true;
  }

  /// The server hands out what it has under a name, wherever that began, and drops it a while after the line is closed.
  Uri _uriFrom(Duration start) {
    final known = _uri.queryParameters;
    return _uri.replace(
      queryParameters: {
        ...known,
        'startTimeTicks': '${start.inTicks}',
        if (_openings++ > 0) 'playSessionId': '${known['playSessionId']}-$_openings',
      },
    );
  }

  void _onEvent(PlayerEvent event) {
    if (event is PlayerInterrupted) {
      // A jump that opens it again must not start it.
      _isPlaying = false;
    }
    _emit(event);
  }

  void _emit(PlayerEvent event) => _isClosed ? null : _events.add(event);

  PlayerSession _requireInner() => _inner ?? (throw const PlayerException('The player is not open'));

  void _requireOpen() => _isClosed ? throw const PlayerException('Closed') : null;
}
