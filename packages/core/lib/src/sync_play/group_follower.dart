import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../observable.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import '../ports.dart';
import '../retry.dart';
import 'group_requests.dart';
import 'group_settings.dart';
import 'server_clock.dart';

/// Where a group is while it plays: at one moment on the server's clock, and running from there.
class _Timeline {
  const _Timeline(this.when, this.position);

  final DateTime when;
  final Duration position;

  Duration at(DateTime now) => position + now.difference(when);
}

/// Keeps the player here where its group is.
///
/// The group says what to play, and when to be where. Carrying that out takes a TV a moment, so it is
/// done one thing at a time: whatever comes in makes the thing before it stop at its next step.
class GroupFollower {
  GroupFollower({
    required QueuePlayer player,
    required Library library,
    required ServerClock clock,
    required GroupRequests requests,
    required GroupSettings settings,
    required Logger logger,
  }) : _player = player,
       _library = library,
       _clock = clock,
       _requests = requests,
       _settings = settings,
       _logger = logger;

  /// After these every member says that it is ready, also when it has the item open already.
  static bool startsOver(PlayQueueUpdateReason? reason) => const {
    PlayQueueUpdateReason.newPlaylist,
    PlayQueueUpdateReason.setCurrentItem,
    PlayQueueUpdateReason.nextItem,
    PlayQueueUpdateReason.previousItem,
  }.contains(reason);

  /// Closer than this is the same place.
  static const _nearly = Duration(milliseconds: 50);
  static const _slowestSeek = Duration(seconds: 3);
  static const _seekMargin = Duration(milliseconds: 300);
  static const _slowestStart = Duration(seconds: 1);

  /// So close to the end there is nothing left to catch up with.
  static const _endMargin = Duration(seconds: 5);

  final QueuePlayer _player;
  final Library _library;
  final ServerClock _clock;
  final GroupRequests _requests;
  final GroupSettings _settings;
  final Logger _logger;

  /// The viewer left the video, while the group goes on without this device.
  final isAside = Observable(false);

  /// The device took the sound away, and has not let the player here go on since. That is nobody's wish, so the group
  /// goes on without waiting, as it does for the official web client.
  bool _isHeld = false;

  /// The viewer sent something to the group, and comes along when it takes that.
  bool _isComingAlong = false;

  List<void Function()> _stops = const [];
  PlayQueueUpdate? _queue;
  final _items = <String, BaseItemDto>{};
  Future<void>? _learning;
  (String, TrackChoice)? _tracks;

  /// The entry the group is at, and the one that is open here.
  String? _wantedId;
  String? _openId;

  /// Whether what the player shows is the group's.
  bool _isShowing = false;
  bool _isStopping = false;
  bool _hasFailed = false;
  bool _isIgnored = false;
  final _ignoring = Retry();

  /// The group had this channel on already, and would wait for this device forever. See [_isPastStart].
  bool _isLate = false;

  /// Set while the group plays. Otherwise it is at [_place].
  _Timeline? _timeline;
  Duration _place = Duration.zero;

  final _movingOn = Retry();
  int _job = 0;
  bool _isBusy = false;
  Completer<bool>? _settling;
  Completer<bool>? _sleeping;
  Timer? _alarm;
  Timer? _doubt;

  Timer? _stall;
  bool _isBuffering = false;

  /// The group went on while this device was still stuck, so it is not asked to wait again.
  bool _isLeftBehind = false;

  /// How long the device takes to do as it is told. Learned, starting with what a TV needs.
  Duration _seekTime = const Duration(seconds: 1);
  Duration _startTime = Duration.zero;

  /// The last start was on time, so being off right after it tells how long starting takes.
  bool _isStartTelling = false;
  DateTime? _nextLook;
  int _skips = 0;

  Playback get _playback => _player.playback;

  Duration get _lead => Duration(milliseconds: _settings.lead.value);

  /// Everyone sees a channel from when they tuned in, so there the group only stops and goes on together.
  bool get _isLive => _playback.state.value.isLive;

  /// The server takes every place in a channel but its beginning for wrong, and asks again after each answer.
  bool get _isPastStart => _isLive && _place > Duration.zero;

  /// Follows a new group, or with [isReturning] the same one again as if it were new.
  void begin({bool isAside = false, bool isReturning = false}) {
    end();
    this.isAside.value = isAside;
    _isHeld = isReturning && _playback.isInterrupted;
    final releases = _playback.releases.listen((_) => goOn());
    _stops = [
      () => unawaited(releases.cancel()),
      _player.state.listen(_onPlayer),
      _playback.state.listen((_) => _watch()),
      _playback.isSeeking.listen((_) => _settle()),
      _playback.position.listen(_onPosition),
      _settings.isWaitedFor.listen((_) => _tellIgnored()),
    ];
    _tellIgnored();
  }

  /// What plays here goes on by itself.
  void end() {
    for (final stop in _stops) {
      stop();
    }
    _stops = const [];
    _interrupt();
    _doubt?.cancel();
    _queue = null;
    _items.clear();
    _wantedId = null;
    _isShowing = false;
    _isIgnored = false;
    _ignoring.cancel();
    _forgetVideo();
    _isComingAlong = false;
    isAside.value = false;
  }

  /// The tracks someone picked are for this device only.
  void choose(String itemId, TrackChoice tracks) => _tracks = (itemId, tracks);

  void onQueue(PlayQueueUpdate update) {
    final last = _queue?.lastUpdate;
    if (last != null && (update.lastUpdate?.isBefore(last) ?? true)) {
      return;
    }

    _doubt?.cancel();
    _queue = update;
    final index = update.playingItemIndex ?? -1;
    final entryId = index < 0 ? null : update.playlist.elementAtOrNull(index)?.playlistItemId;
    final isStart = entryId != _wantedId || startsOver(update.reason);
    _wantedId = entryId;
    if (entryId == null) {
      return _stopHere();
    }

    if (isStart) {
      _timeline = null;
      _place = (update.startPositionTicks ?? 0).ticks;
    }
    if (_isComingAlong && update.reason == PlayQueueUpdateReason.newPlaylist) {
      _isComingAlong = false;
      _return();
    }
    if (isAside.value) {
      return;
    }

    if (isStart) {
      _adopt();
      _load();
    } else if (_isShowing) {
      _adopt();
    }
  }

  void onCommand(SendCommand command) {
    if (command.command == SendCommandType.stop) {
      return _stopHere();
    }

    final when = command.when;
    if (when == null || command.playlistItemId != _wantedId) {
      return;
    }

    _doubt?.cancel();
    _place = (command.positionTicks ?? 0).ticks;
    _timeline = command.command == SendCommandType.unpause ? _Timeline(when, _place) : null;
    // Everyone waits for whoever is told to seek, so a video that is over here opens again.
    final isOver = !_isShowing || (_openId == _wantedId && _playback.state.value.phase == PlaybackPhase.ended);
    if (isOver && !isAside.value && command.command == SendCommandType.seek) {
      _adopt();
      return _load();
    }

    // While the item still loads this is enough. Being ready asks the group once more. And what the device holds would
    // ask it for the sound again.
    if (_openId == null || _openId != _wantedId || _isHeld) {
      return;
    }

    _isLeftBehind = _isBuffering && _timeline != null;
    _isBuffering = false;
    if (_timeline case final _Timeline timeline) {
      _run((isStale) => _play(timeline, isStale));
    } else if (command.command == SendCommandType.pause) {
      _run((isStale) => _pause(when, _place, isStale));
    } else if (command.command == SendCommandType.seek && !_isPastStart) {
      _run((isStale) => _seek(_place));
    }
  }

  /// Moves here at once, because the group answers only after a moment.
  void moveAhead(Duration position) {
    if (_openId == null) {
      unawaited(_playback.seekTo(position));
      return;
    }

    _timeline = null;
    _run((_) async {
      unawaited(_halt());
      await _moveTo(position);
    });
    _askSoon();
  }

  void pauseAhead() {
    _letGo();
    if (_openId == null) {
      return;
    }

    _timeline = null;
    _run((_) => _playback.pause());
    _askSoon();
  }

  /// The device or the viewer lets the player here go on after the device held it. The group says where and whether.
  void goOn() {
    if (!_isHeld) {
      return;
    }

    _isHeld = false;
    _place = _timeline?.at(_clock.now) ?? _place;
    _isLate = _isLate || _isPastStart;
    _tellIgnored();
    if (_openId != null) {
      _run((_) => _seek(_place));
    }
  }

  /// What played here is over. Every member says so, and the first one takes the group along.
  void onEnded() {
    final entryId = _openId;
    if (entryId == null || entryId != _wantedId) {
      return;
    }

    if (_player.queue.state.value.next == null) {
      return _stopHere();
    }

    final request = NextItemRequestDto.of(playlistItemId: entryId);
    _movingOn.begin(() => _requests.send((api) => api.syncPlayNextItem(body: request)));
  }

  /// The next thing the group plays opens here, also after the viewer left the last one. Until then
  /// nothing changes: a group that refuses would wait for a device that shows nothing.
  void comeAlong() => _isComingAlong = true;

  void stayAside() => _isComingAlong = false;

  void _return() {
    isAside.value = _isHeld = false;
    _tellIgnored();
  }

  /// Back to the video the viewer left, where the group is by now.
  void comeBack() {
    if (!isAside.value) {
      return;
    }

    if (_wantedId == null) {
      return _return();
    }

    isAside.value = false;
    _place = _timeline?.at(_clock.now) ?? _place;
    _adopt();
    _load();
  }

  void _load() {
    _forgetVideo();
    _isShowing = true;
    var entry = _player.queue.state.value.current!;
    _run((isStale) async {
      if (_canReuse(entry)) {
        await _halt();
      } else {
        if (entry.item.type == null) {
          // Only then is it known whether this is a video or a song.
          await _learning;
          if (isStale()) {
            return;
          }

          entry = _player.queue.state.value.current!;
        }
        final tracks = _tracks?.$1 == entry.item.id ? _tracks!.$2 : const TrackChoice();
        unawaited(_player.openPaused(from: _place, tracks: tracks));
      }
      if (isStale() || !await _whenSettled()) {
        return;
      }

      _openId = entry.id;
      _isLate = _isPastStart;
      // The group may have moved while this was loading.
      if (await _moveTo(_place)) {
        _tellIgnored();
        await _sayReady(_place);
      }
    });
  }

  /// The same film can be sent again, such as to a group that starts with what already plays here. A channel is
  /// sent again to get everyone to what is broadcast now.
  bool _canReuse(QueueEntry entry) =>
      _isUp && _player.state.value.item?.id == entry.item.id && (!_isLive || _playback.isAtLive);

  /// Waits at a place the group has yet to reach, and starts when it does.
  Future<void> _play(_Timeline timeline, bool Function() isStale) async {
    _nextLook = _clock.now.add(catchUpDelay);
    _isStartTelling = false;
    final isLate = !timeline.when.isAfter(_clock.now);
    // Going on without a break is worth more than being exact, but only when it is playing already.
    final isPlaying = _playback.state.value.phase == PlaybackPhase.playing;
    final limit = isPlaying ? _catchUpAfter : groupTolerance;
    if (isLate && (_isLive || (_expect(timeline) - _playback.position.value).abs() < limit)) {
      return _playback.play();
    }

    await _playback.pause();
    await _playback.locate();
    if (isStale()) {
      return;
    }

    final position = _playback.position.value;
    if (!_isLive && (isLate || (position - timeline.position).abs() > groupTolerance)) {
      // With no time left to get to where the group starts, meet it further on.
      final isShort = timeline.when.difference(_clock.now) < _seekTime;
      final place = isShort ? _expect(timeline) + _seekTime + _seekMargin : timeline.position;
      if ((position - place).abs() > groupTolerance && !await _moveTo(place)) {
        return;
      }

      await _playback.locate();
    }
    // Seeking lands a little off, so this goes by where the player really is.
    final ahead = _isLive ? Duration.zero : _playback.position.value - timeline.position;
    final wait = timeline.when.difference(_clock.now) + ahead - _startTime - _lead;
    if (isStale() || !await _sleep(wait)) {
      return;
    }

    _nextLook = _clock.now.add(catchUpDelay);
    _isStartTelling = wait > Duration.zero;
    await _playback.play();
  }

  Future<void> _pause(DateTime when, Duration position, bool Function() isStale) async {
    if (!await _sleep(when.difference(_clock.now))) {
      return;
    }

    await _playback.pause();
    await _playback.locate();
    if (isStale()) {
      return;
    }

    if ((_playback.position.value - position).abs() > groupTolerance) {
      await _moveTo(position);
    }
  }

  /// Says where the group wants to be, and not where the player landed. Being off by more than the
  /// server accepts would bring another order to seek, which would land just as far off.
  Future<void> _seek(Duration position) async {
    unawaited(_playback.pause());
    if (await _moveTo(position)) {
      await _sayReady(position);
    }
  }

  Future<void> _sayReady(Duration position) => _requests.ready(_openId!, position: position, isPlaying: false);

  /// Returns false when something newer came in the meantime.
  Future<bool> _moveTo(Duration position) async {
    if (_isLive || (_playback.position.value - position).abs() < _nearly) {
      return _whenSettled();
    }

    final started = _clock.now;
    // Too far ahead only means waiting for the others. Too far back would mean another jump.
    unawaited(_playback.seekTo(position, canEndLater: true));
    final hasArrived = await _whenSettled();
    if (hasArrived) {
      _seekTime = _guessSeekTime(_clock.now.difference(started));
    }
    return hasArrived;
  }

  /// Arriving too early costs a moment of waiting. Too late costs being in step, so forget slow ones slowly.
  Duration _guessSeekTime(Duration took) {
    final guess = took > _seekTime ? took : (_seekTime + took) ~/ 2;
    return guess < _slowestSeek ? guess : _slowestSeek;
  }

  void _run(Future<void> Function(bool Function() isStale) work) {
    _interrupt();
    final job = _job;
    _isBusy = true;
    unawaited(
      work(() => job != _job)
          .onError<Exception>((error, stack) => _logger.error('Could not follow the group', error, stack))
          .whenComplete(() {
            if (job == _job) {
              _isBusy = false;
              _watch();
            }
          }),
    );
  }

  void _interrupt() {
    _movingOn.cancel();
    _job++;
    _isBusy = false;
    _alarm?.cancel();
    _stall?.cancel();
    _stall = null;
    final (settling, sleeping) = (_settling, _sleeping);
    _settling = _sleeping = null;
    settling?.complete(false);
    sleeping?.complete(false);
  }

  /// Returns false when woken by something newer.
  Future<bool> _sleep(Duration duration) async {
    if (duration <= Duration.zero) {
      return true;
    }

    final sleeping = _sleeping = Completer();
    _alarm = Timer(duration, () {
      _sleeping = null;
      sleeping.complete(true);
    });
    return sleeping.future;
  }

  bool get _isSettled => _isUp && !_playback.isSeeking.value;

  bool get _isUp {
    final phase = _playback.state.value.phase;
    return _player.state.value.phase == QueuePhase.open &&
        _playback.isOpen &&
        (phase == PlaybackPhase.playing || phase == PlaybackPhase.paused);
  }

  bool get _isBroken =>
      _player.state.value.phase == QueuePhase.failed || _playback.state.value.phase == PlaybackPhase.failed;

  /// Waits until the player shows the picture for where it is. Returns false when it cannot, or when
  /// something newer came.
  Future<bool> _whenSettled() async {
    final job = _job;
    if (!_isSettled) {
      final settling = _settling = Completer();
      if (!await settling.future) {
        return false;
      }
    }

    return job == _job;
  }

  void _settle() {
    if (_isSettled || _isBroken) {
      final settling = _settling;
      _settling = null;
      settling?.complete(_isSettled);
    }
  }

  void _onPlayer(QueuePlayerState state) {
    if (state.phase == QueuePhase.idle && _isShowing && !_isStopping) {
      _stepAside();
    }
    _watch();
  }

  void _stepAside() {
    _interrupt();
    _doubt?.cancel();
    _isShowing = _isHeld = false;
    _forgetVideo();
    isAside.value = true;
    _tellIgnored();
  }

  /// The group has nothing more to show, so the next thing it plays opens here again.
  void _stopHere() {
    _timeline = null;
    _letGo();
    if (!_isShowing) {
      return;
    }

    _interrupt();
    _isShowing = false;
    _forgetVideo();
    _isStopping = true;
    unawaited(_player.stop());
    _isStopping = false;
  }

  void _forgetVideo() {
    _openId = null;
    _hasFailed = false;
    _isBuffering = false;
    _isLeftBehind = false;
    _isStartTelling = false;
    _isLate = false;
    _skips = 0;
  }

  /// Keeps an eye on the player for as long as nothing is being done with it.
  void _watch() {
    _settle();
    if (!_isShowing) {
      return;
    }

    if (_isBroken) {
      _hasFailed = true;
      return _tellIgnored();
    }

    if (_hasFailed && _isSettled) {
      // The viewer tried again, and this time it worked. Or it did by itself, which does not get it the sound.
      _isHeld = _isHeld && _playback.isPaused.value;
      _place = _timeline?.at(_clock.now) ?? _place;
      return _load();
    }

    if (_isHeld) {
      // Music asks for the sound by itself when someone comes back to the app, and then it may have got it.
      return _playback.state.value.phase == PlaybackPhase.playing ? goOn() : null;
    }

    if (_openId != null && _playback.isInterrupted) {
      return _hold();
    }

    final state = _playback.state.value;
    final isStuck = state.phase == PlaybackPhase.loading || (state.phase == PlaybackPhase.playing && state.isStalled);
    if (_isBusy || _openId == null) {
      return;
    }

    if (isStuck) {
      if (_timeline != null && !_isLeftBehind && !_isLive) {
        _stall ??= Timer(groupPatience, _askToWait);
      }
      return;
    }

    _stall?.cancel();
    _stall = null;
    _isLeftBehind = false;
    if (_isBuffering) {
      _goOn(isPlaying: state.phase == PlaybackPhase.playing);
    }
  }

  void _hold() {
    _interrupt();
    _isHeld = true;
    _isBuffering = false;
    _tellIgnored();
  }

  /// What the device holds need not go on by itself any more.
  void _letGo() {
    if (_isHeld) {
      _isHeld = false;
      _tellIgnored();
    }
  }

  /// Told to pause, a player that the device holds would never hear that it may go on.
  Future<void> _halt() async => _isHeld ? null : await _playback.pause();

  void _askToWait() {
    _isBuffering = true;
    _timeline = null;
    unawaited(_requests.buffering(_openId!, position: _playback.position.value));
  }

  /// The picture is back. The others wait further on, so from here this device sets the pace: they
  /// start when it gets to where they are.
  void _goOn({required bool isPlaying}) {
    _isBuffering = false;
    final position = _playback.position.value;
    _place = position;
    _timeline = isPlaying ? _Timeline(_clock.now, position) : null;
    _nextLook = _clock.now.add(catchUpDelay);
    unawaited(_requests.ready(_openId!, position: position, isPlaying: isPlaying));
  }

  /// If the group does not do what was done here ahead of it, being ready brings back what it does.
  void _askSoon() {
    _doubt?.cancel();
    _doubt = Timer(groupQueueLimit, () {
      if (_openId != null) {
        unawaited(_sayReady(_playback.position.value));
      }
    });
  }

  Duration get _catchUpAfter => Duration(milliseconds: _settings.catchUpAfter.value);

  Duration _expect(_Timeline timeline) => timeline.at(_clock.now) + _lead;

  void _onPosition(Duration position) {
    final timeline = _timeline;
    final state = _playback.state.value;
    if (timeline == null || _isBusy || _openId == null || state.phase != PlaybackPhase.playing || state.isLive) {
      return;
    }

    final now = _clock.now;
    final isNearEnd = max(position.inTicks, _expect(timeline).inTicks) > (state.duration - _endMargin).inTicks;
    if (isNearEnd || state.isStalled || now.isBefore(_nextLook ?? now)) {
      return;
    }

    final behind = _expect(timeline) - position;
    if (_isStartTelling) {
      _isStartTelling = false;
      final took = _startTime + behind ~/ 2;
      _startTime = took < Duration.zero ? Duration.zero : (took < _slowestStart ? took : _slowestStart);
    }
    if (behind.abs() < _catchUpAfter) {
      _skips = 0;
      return;
    }

    if (_settings.isCatchingUp.value) {
      _catchUp(timeline);
    }
  }

  void _catchUp(_Timeline timeline) {
    if (_skips == catchUpAttempts) {
      _skips = 0;
      _nextLook = _clock.now.add(catchUpBreak);
      return;
    }

    _skips++;
    _run((isStale) async {
      _logger.debug('Out of step with the group by ${_expect(timeline) - _playback.position.value}');
      await _play(timeline, isStale);
      _nextLook = _clock.now.add(catchUpInterval);
    });
  }

  /// Whether the others go on without waiting for this device.
  void _tellIgnored() {
    final isIgnored = isAside.value || _isHeld || _hasFailed || _isLate || !_settings.isWaitedFor.value;
    if (isIgnored != _isIgnored) {
      _isIgnored = isIgnored;
      _ignoring.begin(() => _requests.ignore(isIgnored: isIgnored));
    }
  }

  void _adopt() {
    _showQueue();
    _learning = _learnNames();
  }

  void _showQueue() {
    final update = _queue!;
    _player.queue.adopt(
      [
        for (final entry in update.playlist)
          QueueEntry(
            id: entry.playlistItemId ?? '',
            item: _items[entry.itemId] ?? BaseItemDto.of(id: entry.itemId),
          ),
      ],
      index: update.playingItemIndex!,
      repeat: RepeatMode(update.repeatMode?.value ?? RepeatMode.repeatNone.value),
      order: update.shuffleMode == GroupShuffleMode.shuffle ? PlaybackOrder.shuffle : PlaybackOrder.defaultValue,
    );
  }

  /// The group sends only IDs, of as many items as someone put in. Asks for those around the current one.
  Future<void> _learnNames() async {
    final update = _queue!;
    final (near, _) = takeAround(update.playlist, update.playingItemIndex!);
    final unknown = {
      for (final entry in near)
        if (entry.itemId case final String id when !_items.containsKey(id)) id,
    };
    try {
      for (final item in await _library.getItems([...unknown])) {
        _items[item.id!] = item;
      }
    } on Exception catch (error, stack) {
      _logger.error('Could not look up the queue of the group', error, stack);
      return;
    }
    if (unknown.isNotEmpty && _isShowing) {
      _showQueue();
    }
  }
}
