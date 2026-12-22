import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import 'guide.dart';

/// Watching television: the channel on screen, how far behind the broadcast it is, and the way to other channels.
class LiveWatch {
  LiveWatch({required Guide guide, required QueuePlayer player, required DateTime Function() now})
    : _guide = guide,
      _player = player,
      _now = now {
    player.state.listen(_onQueue);
    player.playback.state.listen(_onPlayback);
    player.playback.position.listen(_onPosition);
    _onQueue(player.state.value);
  }

  final Guide _guide;
  final QueuePlayer _player;
  final DateTime Function() _now;

  /// The channel on screen, or already the next one while it is being chosen. Null when nothing live is on.
  final channel = Observable<BaseItemDto?>(null);
  BaseItemDto? _tuned;

  /// The one watched before this one.
  BaseItemDto? get previous => _previous;
  BaseItemDto? _previous;

  Timer? _tune;
  int _steps = 0;
  bool _isStepping = false;

  /// When something was on screen, by the clock and by the player.
  ({DateTime at, Duration position})? _start;
  Timer? _pauseLimit;

  Playback get _playback => _player.playback;

  /// How long ago the picture on screen was broadcast.
  Duration get behind {
    final start = _start;
    if (start == null) {
      return Duration.zero;
    }

    final behind = _now().difference(start.at) - (_playback.position.value - start.position);
    return behind.isNegative ? Duration.zero : behind;
  }

  /// The time that belongs to the picture on screen.
  DateTime get shownAt => _now().subtract(behind);

  /// Goes up or down the list of channels, and around its ends. Several presses in a row tune in once.
  Future<void> step(int by) async {
    _steps += by;
    if (_isStepping) {
      return;
    }

    _isStepping = true;
    try {
      while (_steps != 0 && channel.value != null) {
        final from = channel.value!;
        final list = _guide.channels.value;
        final index = await _guide.indexOf(from.id!);
        final total = list.total ?? 0;
        if (total == 0 || channel.value == null) {
          return;
        }

        final next = index == null ? 0 : (index + _steps) % total;
        _steps = 0;
        await list.retry(next);
        // Someone may have picked a channel, or left, meanwhile.
        if (list[next] case final BaseItemDto found when channel.value == from) {
          channel.value = found;
          _tune?.cancel();
          _tune = Timer(channelRest, () => unawaited(goTo(found)));
        }
      }
    } finally {
      _steps = 0;
      _isStepping = false;
    }
  }

  Future<void> goTo(BaseItemDto next) async {
    _tune?.cancel();
    channel.value = next;
    final hasFailed =
        _player.state.value.phase == QueuePhase.failed || _playback.state.value.phase == PlaybackPhase.failed;
    if (_player.state.value.item?.id != next.id || hasFailed) {
      await _player.play(next);
    }
  }

  Future<void> goBack() async {
    if (_previous case final BaseItemDto previous) {
      await goTo(previous);
    }
  }

  /// Leaves out what was missed while paused. The server has no newer picture for us until we tune in again.
  Future<void> catchUp() => _player.retry();

  void _onQueue(QueuePlayerState state) {
    final item = state.item;
    if (item?.type != BaseItemKind.tvChannel) {
      _tune?.cancel();
      _tune = null;
      channel.value = null;
      return;
    }

    if (item!.id != _tuned?.id) {
      _previous = _tuned;
    }
    _tuned = item;
    if (!(_tune?.isActive ?? false)) {
      channel.value = item;
    }
  }

  void _onPlayback(PlaybackState state) {
    _pauseLimit?.cancel();
    if (!state.isLive || (state.phase != PlaybackPhase.playing && state.phase != PlaybackPhase.paused)) {
      _start = null;
      return;
    }

    if (state.phase == PlaybackPhase.paused) {
      _pauseLimit = Timer(livePauseLimit, _letGo);
    }
  }

  /// Broadcasts have a clock of their own, so only the first position tells where we came in.
  void _onPosition(Duration position) {
    if (_playback.state.value.isLive && _playback.state.value.phase == PlaybackPhase.playing) {
      _start ??= (at: _now(), position: position);
    }
  }

  /// While paused, the server keeps the tuner and writes everything to its disk.
  Future<void> _letGo() async {
    _start = null;
    await _playback.suspend();
  }
}
