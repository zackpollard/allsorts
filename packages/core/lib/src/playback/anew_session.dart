import 'dart:async';

import '../constants.dart';
import '../observable.dart';
import 'inner_subtitles.dart';
import 'player.dart';

/// Opens the player anew for a jump, from the wanted place on. For what nobody can move around in, and for a player that
/// begins every video at its beginning.
abstract class AnewSession implements PlayerSession {
  /// Opens the video from [place] on, or from the last place before it where it can begin. Says which that is.
  Future<({PlayerSession session, Duration start})> openAt(Duration place);

  /// What the player means by the beginning of what is open, which is at [start]. It said [before] there, and [now] as soon
  /// as it went on.
  Duration findOrigin({required Duration before, required Duration now, required Duration start}) => before;

  /// Whether the player gets to [place] by itself in what is open, which begins at [start].
  bool canMoveTo(Duration place, {required Duration start}) => false;

  /// Right before a player is closed, unless all of this is closed.
  void onLeaving() {}

  final _events = StreamController<PlayerEvent>.broadcast();
  PlayerSession? _inner;
  StreamSubscription<PlayerEvent>? _innerEvents;
  Future<void> _opening = Future.value();
  bool _isClosed = false;
  bool _isPlaying = false;
  double _speed = 1;
  double _volume = 1;

  /// Where what is open begins, and what the player says there. It may have a clock of its own.
  Duration _base = Duration.zero;
  Duration _origin = Duration.zero;

  /// Whether nothing of it was played yet, and whether the clock did not go on yet.
  bool _isFresh = false;
  bool _isClockNew = false;

  /// Whether the player once ended up elsewhere than where it was sent.
  bool _isLost = false;

  bool _hasMoved = false;

  /// Whether the player moved around in what is open, instead of beginning there.
  bool get hasMoved => _hasMoved;

  /// Whether a jump waits until the player before is closed, which takes as long as it takes.
  final isLeaving = Observable(false);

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

    if (await _moveTo(position)) {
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
  Future<Duration> getPosition() async {
    final (base, origin, inner) = (_base, _origin, _requireInner());
    final now = await inner.getPosition();
    if (!_isClockNew || !_isPlaying || now == origin || inner != _inner) {
      return base + now - origin;
    }

    _isClockNew = false;
    return base + now - (_origin = findOrigin(before: origin, now: now, start: base));
  }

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
  Future<List<InnerTrack>> listSubtitles() async => const [];

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) => const Stream.empty();

  @override
  Future<bool> selectAudio(int? Function(int count) find) async => false;

  @override
  Future<ShownRange?> getShownRange() async => _inner?.getShownRange();

  @override
  Future<PictureWork?> getPictureWork() async => _inner?.getPictureWork();

  /// It comes in one quality, and is asked for anew for another.
  @override
  Future<void> setBitrate(int bitrate) async {}

  @override
  Future<Arrival> getArrival() async => await _inner?.getArrival() ?? const Arrival();

  /// What is open need not have answered yet, and a player may never do so. Only one that is still to come is waited for.
  @override
  Future<void> close() async {
    _isClosed = true;
    await (_inner?.close() ?? _opening);
    unawaited(_innerEvents?.cancel());
    unawaited(_events.close());
  }

  /// Whether the player got there in what is open. That is quicker than another one, which first waits for the end of this.
  Future<bool> _moveTo(Duration place) async {
    final inner = _inner;
    if (inner == null || _isLost || !canMoveTo(place, start: _base)) {
      return false;
    }

    try {
      if (_isClockNew) {
        await getPosition();
      }
      if (_isClockNew) {
        return false;
      }

      await inner.seek(_origin + place - _base);
      final now = await inner.getPosition();
      // It may count from elsewhere after a jump.
      Duration stray(Duration origin) => (_base + now - origin - place).abs();
      final other = stray(_base) < stray(Duration.zero) ? _base : Duration.zero;
      if (stray(other) + landingSlack < stray(_origin)) {
        _origin = other;
      }
      _isLost = stray(_origin) > strayLimit;
      return _hasMoved = !_isLost;
    } on PlayerException {
      return false;
    }
  }

  Future<void> _openAt(Duration place) {
    final opening = _replace(place);
    _opening = opening.onError<Exception>((_, _) {});
    return opening;
  }

  Future<void> _replace(Duration place) async {
    _requireOpen();
    final old = _inner;
    _inner = null;
    _isClockNew = _hasMoved = false;
    unawaited(_innerEvents?.cancel());
    if (old != null) {
      isLeaving.value = true;
      onLeaving();
      await old.close().whenComplete(() => isLeaving.value = false);
    }
    _requireOpen();
    final (session: inner, :start) = await openAt(place);
    _inner = inner;
    try {
      _requireOpen();
      _innerEvents = inner.events.listen(_onEvent);
      await inner.prepare();
    } on PlayerException {
      // One that never got anywhere cannot say where it is.
      _inner = null;
      if (!_isClosed) {
        onLeaving();
      }
      await inner.close();
      rethrow;
    }

    if (_volume < 1) {
      await inner.setVolume(_volume);
    }
    if (_speed != 1) {
      await inner.setSpeed(_speed);
    }
    _origin = await inner.getPosition();
    _base = start;
    _isFresh = _isClockNew = true;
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
