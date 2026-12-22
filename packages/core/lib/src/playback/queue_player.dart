import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/library.dart';
import '../music/loudness.dart';
import '../music/music_facts.dart';
import '../observable.dart';
import '../ports.dart';
import '../preferences.dart';
import 'play_queue.dart';
import 'playback.dart';

enum QueuePhase {
  idle,

  /// Fetching what the server knows about the next item.
  loading,

  /// Handed over to [Playback], which has phases of its own.
  open,

  /// One video is over and the next is announced.
  upNext,

  /// The item itself could not be fetched.
  failed,
}

class QueuePlayerState {
  const QueuePlayerState({this.phase = QueuePhase.idle, this.item, this.failure, this.secondsLeft});

  final QueuePhase phase;
  final BaseItemDto? item;
  final Exception? failure;

  /// Until the next one starts by itself. Null when it waits to be asked.
  final int? secondsLeft;
}

/// Plays a queue on the device's one player: opens each item, moves on at its end,
/// and is what every remote controls, whether in the hand or on a phone.
///
/// Whoever hosts it calls [tick] about twice a second while it is not idle.
class QueuePlayer {
  QueuePlayer({
    required this.playback,
    required this.queue,
    required Library library,
    required DevicePreferences device,
    required PersonPreferences person,
    required Logger logger,
    DateTime Function()? now,
  }) : _library = library,
       _device = device,
       _person = person,
       _logger = logger,
       _now = now ?? DateTime.now {
    playback.state.listen(_onPlayback);
    queue.state.listen((_) => _onQueue());
    person.loudness.listen((_) => unawaited(_applyLoudness()));
  }

  final Playback playback;
  final PlayQueue queue;
  final Library _library;
  final DevicePreferences _device;
  final PersonPreferences _person;
  final Logger _logger;
  final DateTime Function() _now;

  final state = Observable(const QueuePlayerState());

  /// Every request to play takes a new number. Work that finds its number is old gives up.
  int _attempt = 0;
  Duration _from = Duration.zero;
  TrackChoice _tracks = const TrackChoice();
  Duration _countdown = Duration.zero;
  DateTime? _countedAt;

  /// What just ended while the next one is announced.
  QueueEntry? _ended;

  /// Set while the app is out of sight, where the device takes the player away.
  Completer<void>? _hidden;

  /// When going out of sight cut the music off.
  DateTime? _musicCutAt;
  int _brokenSongs = 0;

  bool get isIdle => state.value.phase == QueuePhase.idle;

  /// Plays an item, followed by whatever belongs after it, such as later episodes.
  Future<void> play(BaseItemDto item, {Duration from = Duration.zero, TrackChoice tracks = const TrackChoice()}) async {
    queue.replace([item]);
    final entry = queue.state.value.current;
    final started = _open(from: from, tracks: tracks);
    try {
      final following = await _library.getFollowing(item);
      if (queue.state.value.entries.contains(entry)) {
        queue.add(following);
      }
    } on Exception catch (error, stack) {
      _logger.error('Could not find out what comes next', error, stack);
    }
    await started;
  }

  Future<void> playAll(
    List<BaseItemDto> items, {
    int start = 0,
    Duration from = Duration.zero,
    bool isShuffled = false,
  }) async {
    if (items.isEmpty) {
      return;
    }

    queue.replace(items, start: start, isShuffled: isShuffled);
    await _open(from: from);
  }

  // Screens and remotes press these rather than [playback]'s own, so there is one place that knows
  // what the viewer asked for.
  Future<void> unpause() => playback.play();

  Future<void> pause() => playback.pause();

  Future<void> togglePause() => playback.togglePause();

  Future<void> seekTo(Duration position) => playback.seekTo(position);

  Future<void> seekBy(Duration offset) => playback.seekBy(offset);

  Future<void> next() => goTo(queue.state.value.after);

  /// Goes back to the start first, like every music player.
  Future<void> previous() async {
    final before = queue.state.value.before;
    if (before == null || playback.position.value > restartLimit) {
      return playback.seekTo(Duration.zero);
    }

    await goTo(before);
  }

  Future<void> goTo(QueueEntry? entry) async {
    if (queue.goTo(entry)) {
      await _open();
    }
  }

  Future<void> retry() {
    final canGoOn = state.value.phase == QueuePhase.open && playback.state.value.source != null;
    return canGoOn ? playback.retry() : _open(from: _from, tracks: _tracks);
  }

  Future<void> stop() async {
    _attempt++;
    state.value = const QueuePlayerState();
    queue.clear();
    await playback.stop();
  }

  /// The TV takes the player away from hidden apps, so give it back in good order.
  Future<void> suspend() async {
    if (_hidden == null) {
      _hidden = Completer();
      _musicCutAt = _isMusicOn ? _now() : null;
    }
    await playback.suspend();
  }

  void resume() {
    // The TV may have stopped our clock as well, so the time away is not on it.
    _countedAt = _now();
    _hidden?.complete();
    _hidden = null;
    final cutAt = _musicCutAt;
    _musicCutAt = null;
    if (cutAt != null && _now().difference(cutAt) < musicReturnLimit) {
      unawaited(playback.play());
    }
  }

  bool get _isMusicOn {
    final phase = playback.state.value.phase;
    final isOn = phase == PlaybackPhase.playing || phase == PlaybackPhase.loading;
    return isOn && state.value.phase == QueuePhase.open && _isHeard;
  }

  bool get _isHeard => state.value.item?.isHeard ?? false;

  Future<void> _applyLoudness() async {
    if (state.value.item case final BaseItemDto item) {
      await playback.setVolume(volumeOf(item, _person.loudness.value));
    }
  }

  Future<void> tick() async {
    _count();
    await playback.tick();
  }

  Future<void> _open({Duration from = Duration.zero, TrackChoice tracks = const TrackChoice()}) async {
    final attempt = ++_attempt;
    final entry = queue.state.value.current!;
    _from = from;
    _tracks = tracks;
    state.value = QueuePlayerState(phase: QueuePhase.loading, item: entry.item);
    // The previous item must not run on, or even end, while the next one loads.
    final stopped = playback.stop();
    try {
      final item = await _library.getItem(entry.item.id!);
      await stopped;
      await _hidden?.future;
      if (attempt != _attempt) {
        return;
      }

      state.value = QueuePlayerState(phase: QueuePhase.open, item: item);
      await _applyLoudness();
      final maxBitrate = item.isHeard ? _device.maxMusicBitrate.value : _device.maxBitrate.value;
      await playback.start(item, from: from, tracks: tracks, maxBitrate: maxBitrate, entryId: entry.id);
    } on Exception catch (error, stack) {
      if (attempt != _attempt) {
        return;
      }

      _logger.error('Could not open the item', error, stack);
      if (error is RequestRejected && _passOver()) {
        return;
      }

      state.value = QueuePlayerState(phase: QueuePhase.failed, item: entry.item, failure: error);
    }
  }

  void _onPlayback(PlaybackState playing) {
    if (state.value.phase != QueuePhase.open) {
      return;
    }

    switch (playing.phase) {
      case PlaybackPhase.ended:
        _onEnded();
      case PlaybackPhase.playing:
        _brokenSongs = 0;
      case PlaybackPhase.failed when playing.problem != PlaybackProblem.serverUnreachable:
        _passOver();
      case _:
    }
  }

  /// One song that cannot be played does not end the music. Several in a row do.
  bool _passOver() {
    final after = queue.state.value.after;
    if (!_isHeard || after == null || ++_brokenSongs >= brokenSongLimit) {
      return false;
    }

    unawaited(goTo(after));
    return true;
  }

  void _onEnded() {
    final next = queue.state.value.next;
    if (next == null) {
      unawaited(stop());
      return;
    }

    if (!_isAnnounced(next.item)) {
      unawaited(goTo(next));
      return;
    }

    _ended = queue.state.value.current;
    final isAutomatic = _person.isAutoplayOn.value;
    _countdown = upNextCountdown;
    _countedAt = _now();
    state.value = QueuePlayerState(
      phase: QueuePhase.upNext,
      item: state.value.item,
      secondsLeft: isAutomatic ? _countdown.inSeconds : null,
    );
  }

  /// The announced one may be taken out of the queue.
  void _onQueue() {
    final isOver = queue.state.value.current == _ended && queue.state.value.after == null;
    if (state.value.phase == QueuePhase.upNext && isOver) {
      unawaited(stop());
    }
  }

  /// Episodes are worth a pause. Songs, and the parts of one film, run on.
  bool _isAnnounced(BaseItemDto next) =>
      next.type == BaseItemKind.episode && queue.state.value.repeat != RepeatMode.repeatOne;

  void _count() {
    if (state.value.phase != QueuePhase.upNext || state.value.secondsLeft == null) {
      return;
    }

    final now = _now();
    if (_hidden == null) {
      _countdown -= now.difference(_countedAt!);
    }
    _countedAt = now;
    if (_countdown <= Duration.zero) {
      unawaited(next());
      return;
    }

    final seconds = (_countdown.inMilliseconds / 1000).ceil();
    if (seconds != state.value.secondsLeft) {
      state.value = QueuePlayerState(phase: QueuePhase.upNext, item: state.value.item, secondsLeft: seconds);
    }
  }
}
