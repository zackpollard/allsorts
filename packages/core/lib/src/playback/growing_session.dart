import 'dart:async';
import 'dart:math';

import '../constants.dart';
import 'capabilities.dart';
import 'growing_list.dart';
import 'inner_subtitles.dart';
import 'player.dart';

/// Plays a video that is still being made, and moves around in all there is of it: a channel since it was
/// opened, or a recording that is running.
///
/// Not every player can move around in such a video. Where it cannot, each jump opens the player again, on a
/// list of our own that starts at the wanted piece.
class GrowingSession implements PlayerSession {
  GrowingSession({
    required Uri uri,
    required VideoPlayer player,
    required PlaylistRelay relay,
    required DateTime Function() now,
    this.canPlayerSeek = false,
    this.piecesAhead,
    this.picture,
    this.isSoundAlone = false,
    this.onBegunLate,
  }) : _uri = uri,
       _player = player,
       _relay = relay,
       _now = now;

  final Uri _uri;
  final VideoPlayer _player;
  final PlaylistRelay _relay;
  final DateTime Function() _now;

  /// Whether a jump is quick. If not, it is worth waiting for the last of several.
  final bool canPlayerSeek;

  /// See [PlaybackCapabilities.piecesAhead].
  final int? piecesAhead;

  /// See [VideoPlayer.open].
  final ExpectedPicture? picture;
  final bool isSoundAlone;

  /// Called when the server has begun with the video although nobody wants it any more. It was told so before it had
  /// anything to end.
  final void Function()? onBegunLate;

  final _events = StreamController<PlayerEvent>.broadcast();
  PlayerSession? _inner;
  StreamSubscription<PlayerEvent>? _innerEvents;
  Future<void> _opening = Future.value();
  bool _isPlaying = false;
  double _speed = 1;
  final _closing = Completer<void>();
  bool get _isClosed => _closing.isCompleted;
  double _volume = 1;

  /// Where the player's list starts, and what the player says at its start. Broadcasts have clocks of their own.
  Duration _base = Duration.zero;
  Duration _origin = Duration.zero;

  /// Where the last jump led, or where the player has been seen since. Until it has begun, where it is to begin.
  Duration get position => _beginning ?? _position;
  Duration? get _beginning => _start ?? _jump.start;
  Duration _position = Duration.zero;
  var _jump = _Jump();

  /// Where to go once playing, also when that is the beginning. Left alone, such players start near the end of
  /// what there is. And only told to play first and to jump then, they show a picture at once.
  Duration? _start;

  /// Whether it is about more than joining in.
  bool _isPlaceWanted = false;

  /// Whether it plays from somewhere else than was asked for, because the player would not go there.
  bool get hasMissedStart => _hasMissedStart;
  bool _hasMissedStart = false;

  GrowingList? _list;
  Future<void>? _reading;
  DateTime? _readAt;
  DateTime? _triedAt;

  /// When pieces came, as far as anyone can tell, and how long the video was then. The newest last, and one from
  /// before the last [growingPaceSpan].
  final _arrivals = <({DateTime at, Duration length})>[];
  bool _isCatchingUp = true;

  /// Whether the server is still handing over what there was before the video was opened.
  bool get isCatchingUp => _isCatchingUp && !isComplete;
  Duration _reach = Duration.zero;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  /// Whether the last piece has come.
  bool get isComplete => _list?.isComplete ?? false;

  /// How much there is of the video so far. Null until the server has said.
  Duration? get reach {
    final list = _list;
    if (list != null && list.isComplete) {
      return list.length;
    }

    _readOnceOlderThan(_isCatchingUp ? growingListQuickLifetime : growingListLifetime);
    if (list == null || list.count == 0) {
      return null;
    }

    final sinceRead = _now().difference(_readAt!);
    final grown = sinceRead < growingListLifetime ? sinceRead : growingListLifetime;
    return _reach = _longest(_reach, list.length + grown);
  }

  /// Whether [seek] gets as close to live as there is by the time that it goes there, however far on it is sent. Before
  /// it plays, it only notes the place, and once the end is known there is nothing to find out.
  bool get findsLive => canPlayerSeek && _start == null && !isComplete;

  /// How far ahead a jump gets, going by the pieces that must have come since the last look at the list. Never further
  /// than it then does, as long as they do come. Null until the server has said what there is.
  Duration? get farthest {
    final list = _list;
    if (list == null || list.count == 0) {
      return null;
    }

    if (list.isComplete) {
      return canPlayerSeek ? list.length : list.startOf(_lastStart(list.count));
    }

    final waited = _isLagging(list, list.longest) ? Duration.zero : _now().difference(_arrivals.last.at);
    final span = waited > growingListLifetime ? growingListLifetime : _longest(waited, Duration.zero);
    if (canPlayerSeek) {
      return _findLast(list.length + list.growthDue(span));
    }

    final first = _lastStart(list.count + list.countDue(span));
    return list.startOf(first) + list.shortestPiece * max(0, first - list.count);
  }

  /// The newest there is on the server. Where [reach] goes on for the timeline, this stands still as soon as the
  /// channel does. Null when nobody knows, and once nothing more will come. Being asked for it, the list is read
  /// more often.
  Duration? get edge {
    final list = _list;
    final newest = _arrivals.lastOrNull;
    if (isComplete) {
      return null;
    }

    _readOnceOlderThan(growingListQuickLifetime);
    if (list == null || newest == null || _isOver(growingListLifetime, since: _readAt)) {
      return null;
    }

    // Until a piece is due, the next one is on its way. Of a channel that lags, only what is there counts.
    return _isLagging(list, _findStep(list)) ? list.length : list.length + _now().difference(newest.at);
  }

  /// Whether the video has grown by more than a [step] less than the clock went on. What came since the last look at
  /// the list is not known yet, so only what that look showed counts. And when a piece came is a guess, as far off as
  /// two looks are apart.
  bool _isLagging(GrowingList list, Duration step) => _arrivals.any(
    (arrival) => _readAt!.difference(arrival.at) - (list.length - arrival.length) > step + growingListQuickLifetime,
  );

  /// In what steps the video grows: by a piece, or by the several that some channels bring at once.
  Duration _findStep(GrowingList list) {
    var step = list.longest;
    for (final (index, arrival) in _arrivals.skip(1).indexed) {
      final before = _arrivals[index];
      final waited = arrival.at.difference(before.at);
      final grown = arrival.length - before.length;
      // What grows faster than the clock goes on was there before.
      final burst = grown < waited ? grown : waited;
      step = _longest(step, burst < growingBurstLimit ? burst : growingBurstLimit);
    }
    return step;
  }

  /// All pieces known by now.
  GrowingList? get list => _list;

  /// When they were last looked for.
  DateTime? get listedAt => _readAt;

  /// Whether the newest piece has been there long enough for a player to have it. Players look for it twice in the time
  /// that a piece lasts.
  bool get isNewestOld => _arrivals.isNotEmpty && _now().difference(_arrivals.last.at) > _list!.longest ~/ 2;

  /// The pieces that make up the last [span] of what there is, the newest first.
  Iterable<VideoPiece> newest(Duration span) => _list?.newest(span) ?? const [];

  /// Without a [start] it joins in as the first piece comes.
  @override
  Future<void> prepare({Duration? start}) async {
    if (start != null && !canPlayerSeek) {
      return _openAt(start);
    }

    _isPlaceWanted = start != null;
    await _open(_uri, base: Duration.zero, start: start, after: _findPieces());
    if (start != null) {
      await _waitFor(start);
    }
    _start = canPlayerSeek ? start ?? Duration.zero : null;
  }

  /// Completes once the server has the first pieces, which is when the player may ask for them. Says how much there is. That of a Samsung TV
  /// goes on asking for a minute after the server said no, and does not tell. And one request has to be enough: of two
  /// that wait for the same pieces, the server serves the second by starting all over when someone leaves meanwhile.
  Future<Duration> _findPieces() async {
    try {
      final list = await askForPieceList(_uri, relay: _relay);
      if (!_isClosed) {
        final text = await _relay.read(list, limit: growingWaitLimit);
        if (!_isClosed) {
          return (GrowingList(list)..read(text)).length;
        }
      }
      onBegunLate?.call();
    } on StreamRefused {
      rethrow;
    } on PlayerException {
      // The player may have more luck, and otherwise says what is wrong.
    }
    return Duration.zero;
  }

  @override
  Future<void> play() async {
    _isPlaying = true;
    await _inner?.play();
    if (_start case final Duration start) {
      _start = null;
      final jump = _beginJump()..start = start;
      final askedAt = _now();
      var isThere = await _goToStart(start, jump);
      // One that thought about it for so long had its chance.
      if (!isThere && _now().difference(askedAt) < seekLimit) {
        await Future<void>.delayed(growingSecondTryDelay);
        isThere = await _goToStart(start, jump);
      }
      jump.start = null;
      // Of a channel that was just opened, any place near live will do.
      _hasMissedStart = !isThere && !jump.isGivenUp && (_isPlaceWanted || start > Duration.zero);
    }
  }

  /// Where this fails, the player still shows something, and says itself what.
  Future<bool> _goToStart(Duration start, _Jump jump) async {
    try {
      _requireOpen();
      await _seekInPlayer(start, jump).timeout(growingStartLimit);
      return true;
    } on PlayerException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    await _inner?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_start != null) {
      final last = farthest;
      _start = last != null && position > last ? last : position;
      return;
    }

    if (canPlayerSeek) {
      return _seekInPlayer(position, _beginJump());
    }

    try {
      await _openAt(position);
      if (_isPlaying) {
        await _inner?.play();
      }
      if (_speed != 1) {
        await _inner?.setSpeed(_speed);
      }
    } on PlayerException catch (error) {
      // The player that was open before is gone, so this is more than a jump that did not work out.
      _emit(PlayerFailed(error.reason));
      rethrow;
    }
  }

  Future<void> _seekInPlayer(Duration position, _Jump jump) async {
    final isAhead = position > _position;
    if (isAhead) {
      await _readQuietly();
    }
    final target = _keepOffEnd(position);
    // Already as close to the end as it gets.
    if (isAhead && target <= _position) {
      return;
    }

    await _askUntilKnown(target, jump);
    // Nobody asks the player where it is while it is paused.
    if (jump == _jump) {
      _position = target;
    }
  }

  /// A player refuses to go to what it has not seen yet, and sees it a moment later.
  Future<void> _askUntilKnown(Duration target, _Jump jump) async {
    while (true) {
      _requireOpen();
      if (jump.isGivenUp) {
        throw const PlayerException('Someone wants to go elsewhere');
      }

      try {
        return await _requireInner().seek(target);
      } on PlayerException {
        if (!_isNews(target)) {
          rethrow;
        }
      }
      await Future<void>.delayed(growingSecondTryDelay);
    }
  }

  /// Someone wants to go elsewhere, and a jump may still be waiting for the player to know the place.
  void giveUpJump() => _jump.isGivenUp = true;

  /// The one before may still be waiting, which is what the start does without anyone else knowing.
  _Jump _beginJump() {
    giveUpJump();
    return _jump = _Jump();
  }

  /// Whether [place] came in so lately that a player may not know of it.
  bool _isNews(Duration place) {
    final seen = _arrivals.where((arrival) => _isOver(growingNewsSpan, since: arrival.at)).lastOrNull?.length;
    final known = seen ?? Duration.zero;
    return place > known && _arrivals.isNotEmpty && _arrivals.last.length > known;
  }

  Duration _keepOffEnd(Duration position) {
    final list = _list;
    if (list == null || list.isComplete && position <= list.length) {
      return position;
    }

    final last = _findLast(list.length);
    return position < last ? position : last;
  }

  /// How close to live a player that jumps by itself can be in what is so long by now.
  Duration _findLast(Duration length) => _longest(length - growingLiveDistance, Duration.zero);

  @override
  Future<List<InnerTrack>> listSubtitles() async => const [];

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) => const Stream.empty();

  @override
  Future<bool> selectAudio(int? Function(int count) find) => _requireInner().selectAudio(find);

  @override
  Future<ShownRange?> getShownRange() async => _inner?.getShownRange();

  @override
  Future<PictureWork?> getPictureWork() async => _inner?.getPictureWork();

  /// What is still being made comes in one quality.
  @override
  Future<void> setBitrate(int bitrate) async {}

  @override
  Future<Arrival> getArrival() async => await _inner?.getArrival() ?? const Arrival();

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    await _inner?.setVolume(volume);
  }

  @override
  Future<bool> setSpeed(double speed) async {
    final isObeyed = await _requireInner().setSpeed(speed);
    _speed = isObeyed ? speed : 1;
    return isObeyed;
  }

  @override
  Future<Duration> getPosition() async {
    if (_beginning case final Duration beginning) {
      return beginning;
    }

    final base = _base;
    final reported = await _requireInner().getPosition() - _origin;
    return _position = base + _longest(reported, Duration.zero);
  }

  /// What is open need not have answered yet, and a player may never do so. Only one that is still to come is waited for.
  @override
  Future<void> close() async {
    if (!_isClosed) {
      _closing.complete();
    }
    await (_inner?.close() ?? _opening);
    unawaited(_innerEvents?.cancel());
    unawaited(_events.close());
  }

  Future<void> _openAt(Duration position) async {
    await _waitFor(position);
    final list = _list!;
    final last = _lastStart(list.count);
    var first = min(list.nearest(position), last);
    // A jump ahead has to get somewhere, however long the pieces are.
    if (position > _position && list.startOf(first) <= _position && first < last) {
      first++;
    }
    DateTime? askedAt;
    final uri = await _relay.offer(() async {
      final since = askedAt ??= _now();
      await _readQuietly();
      // Players may start near the end of what they see at first, so they do not see all of it at first.
      return list.write(
        first: first,
        limit: _isOver(growingHoldBack, since: since) ? null : growingStartPieces,
      );
    });
    await _open(uri, base: list.startOf(first));
  }

  /// Starting on the very last piece, the picture would stop and wait at once.
  int _lastStart(int count) => max(0, count - growingStartPieces);

  /// After opening, the server needs a moment to get to where the video is by now.
  Future<void> _waitFor(Duration position) async {
    final deadline = _now().add(growingWaitLimit);
    while (true) {
      _requireOpen();
      await _read();
      _requireOpen();
      final list = _list!;
      if (list.count > 0 && (list.isComplete || list.length + growingListLifetime > position)) {
        return;
      }

      if (_now().isAfter(deadline)) {
        throw const PlayerException('The server did not get to that point');
      }

      await Future<void>.delayed(growingListQuickLifetime);
    }
  }

  /// [after] is what the player has to wait for once it is there itself. It says how much there is by then, and only
  /// within that can a player begin at [start].
  Future<void> _open(Uri uri, {required Duration base, Duration? start, Future<Duration>? after}) {
    final opening = _replace(uri, base: base, start: start, after: after?..ignore());
    _opening = opening.onError<Exception>((_, _) {});
    return opening;
  }

  Future<void> _replace(Uri uri, {required Duration base, Duration? start, Future<Duration>? after}) async {
    final old = _inner;
    _inner = null;
    unawaited(_innerEvents?.cancel());
    await old?.close();
    _requireOpen();
    final inner = await _player.open(uri, isGrowing: true, picture: picture, isSoundAlone: isSoundAlone);
    if (_isClosed) {
      await inner.close();
      _requireOpen();
    }

    _inner = inner;
    _innerEvents = inner.events.listen(_onEvent);
    var reach = Duration.zero;
    if (after != null) {
      reach = await Future.any([after, _closing.future.then((_) => Duration.zero)]);
      _requireOpen();
    }
    await inner.prepare(start: start != null && start < reach ? start : null);
    if (_volume < 1) {
      await inner.setVolume(_volume);
    }
    _origin = canPlayerSeek ? Duration.zero : await inner.getPosition();
    _base = _position = base;
  }

  Future<void> _onEvent(PlayerEvent event) async {
    if (event is PlayerInterrupted) {
      // A jump that opens another player must not start it.
      _isPlaying = false;
    }
    if (event is! PlayerEnded) {
      return _emit(event);
    }

    await _readQuietly();
    _emit(_list?.isComplete ?? false ? event : const PlayerFailed('The video stopped before its end'));
  }

  void _emit(PlayerEvent event) {
    if (!_isClosed) {
      _events.add(event);
    }
  }

  void _readOnceOlderThan(Duration age) {
    if (_isOver(age, since: _triedAt)) {
      unawaited(_readQuietly());
    }
  }

  /// Also once the clock of the device was put back, because then nobody knows how long ago anything was.
  bool _isOver(Duration span, {required DateTime? since}) {
    final now = _now();
    return since == null || since.isAfter(now) || now.difference(since) >= span;
  }

  Future<void> _read() => _reading ??= _readList().whenComplete(() => _reading = null);

  /// The player can carry on for a while with what is known.
  Future<void> _readQuietly() => _read().onError<PlayerException>((_, _) {});

  Future<void> _readList() async {
    _triedAt = _now();
    final list = _list ??= GrowingList(await askForPieceList(_uri, relay: _relay));
    final before = list.length;
    final last = _readAt;
    await _readNew(list);
    final now = _readAt = _now();
    // After the clock was put back, everything starts anew, with what is there as if it had just come.
    final since = last != null && last.isAfter(now) ? null : last;
    if (since == null) {
      _arrivals.clear();
    }
    final grown = list.length - before;
    if (grown > Duration.zero || (since == null && list.count > 0)) {
      _arrivals.add((at: _guessArrival(grown, after: since, before: now), length: list.length));
      while (_arrivals.length > 1 && now.difference(_arrivals[1].at) > growingPaceSpan) {
        _arrivals.removeAt(0);
      }
    }
    final expected = (since == null ? Duration.zero : now.difference(since)) + growingListQuickLifetime * 2;
    _isCatchingUp = !list.isComplete && grown > expected;
  }

  /// The server never shortens its list. After an evening it is longer than a second of the video, so only what is
  /// new is read, wherever the server allows that.
  Future<void> _readNew(GrowingList list) async {
    if (list.rest case (:final file, :final from)) {
      final text = await _relay.readFrom(file, from);
      if (text != null && list.isRest(text)) {
        return list.read(text, from: from);
      }
    }

    list.read(await _relay.read(list.uri));
  }

  /// Between two looks at the list, a piece came when it was due: as long after the one before as it is itself.
  DateTime _guessArrival(Duration length, {required DateTime? after, required DateTime before}) {
    final due = _arrivals.lastOrNull?.at.add(length);
    if (due == null || due.isAfter(before)) {
      return before;
    }

    return after != null && due.isBefore(after) ? after : due;
  }

  PlayerSession _requireInner() => _inner ?? (throw const PlayerException('The player is not open'));

  void _requireOpen() => _isClosed ? throw const PlayerException('Closed') : null;

  static Duration _longest(Duration a, Duration b) => a > b ? a : b;
}

/// One jump of a player that jumps by itself.
class _Jump {
  /// Where the player is to begin, as long as it is on its way there.
  Duration? start;
  bool isGivenUp = false;
}
