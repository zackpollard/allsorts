import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import 'guide.dart';
import 'programme.dart';

/// Watching television: the channel on screen, how far behind the broadcast it is, and the way to other channels.
class LiveWatch {
  LiveWatch({required Guide guide, required QueuePlayer player, required DateTime Function() now})
    : _guide = guide,
      _player = player,
      _now = now {
    player.state.listen(_onQueue);
    player.playback.state.listen(_onPlayback);
    _onQueue(player.state.value);
  }

  final Guide _guide;
  final QueuePlayer _player;
  final DateTime Function() _now;

  /// The channel on screen, or already the next one while it is being chosen. Null when nothing live is on.
  final channel = Observable<BaseItemDto?>(null);

  /// The channel watched last, also after someone has left it.
  BaseItemDto? get last => _tuned;
  BaseItemDto? _tuned;

  /// Grows whenever a channel is picked, also when it is the one that is on already. Going over channels picks none.
  final picks = Observable<int>(0);

  /// The one watched before this one.
  BaseItemDto? get previous => _previous;
  BaseItemDto? _previous;

  /// What a group was asked for last, until it is there or has refused.
  String? _askedId;

  Timer? _tune;
  int _steps = 0;
  bool _isStepping = false;

  Timer? _pauseLimit;

  Playback get _playback => _player.playback;

  /// How long ago the picture on screen was broadcast. The next channel starts anew, however far behind this one is.
  Duration get behind => _playback.state.value.item?.id == channel.value?.id ? _playback.behind : Duration.zero;

  /// Whether there is anything newer worth going to.
  bool get isBehind => _playback.isBehind;

  /// The time that belongs to the picture on screen.
  DateTime get shownAt => _now().subtract(behind);

  /// The time that belongs to a place in the video.
  DateTime timeOf(Duration position) => _now().subtract(_playback.reach.value - position);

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
        final index = _guide.knownIndexOf(from.id!) ?? await _guide.indexOf(from.id!);
        final total = list.total ?? 0;
        if (total == 0 || channel.value == null) {
          return;
        }

        final next = index == null ? 0 : (index + _steps) % total;
        _steps = 0;
        final loading = list.retry(next);
        if (list[next] == null) {
          await loading;
        }
        // Someone may have picked a channel, or left, meanwhile.
        if (list[next] case final BaseItemDto found when channel.value == from) {
          channel.value = found;
          _tune?.cancel();
          _tune = Timer(channelRest, () => unawaited(_tuneIn(found)));
        }
      }
    } finally {
      _steps = 0;
      _isStepping = false;
    }
  }

  Future<void> goTo(BaseItemDto next) {
    if (channel.value != null) {
      channel.value = next;
    }
    picks.value++;
    return _tuneIn(next);
  }

  Future<void> _tuneIn(BaseItemDto next) async {
    _tune?.cancel();
    final hasFailed =
        _player.state.value.phase == QueuePhase.failed || _playback.state.value.phase == PlaybackPhase.failed;
    // A group that is on its way elsewhere has to hear that someone wants to stay.
    final isStaying = _player.director == null || _askedId == null;
    if (_player.state.value.item?.id == next.id && !hasFailed && isStaying) {
      return;
    }

    if (_player.director != null) {
      _askedId = next.id;
      // A group that does not take it says nothing. What is on then stays on.
      _tune = Timer(groupQueueLimit, () {
        _askedId = null;
        _onQueue(_player.state.value);
      });
    }
    await _player.play(next);
  }

  /// Goes to the channel a programme is on.
  Future<void> goToProgramme(Programme programme) => goTo(_guide.channelOf(programme));

  Future<void> goBack() async {
    if (_previous case final BaseItemDto previous) {
      await goTo(previous);
    }
  }

  /// Goes to what is broadcast now.
  Future<void> catchUp() => _player.catchUp();

  void _onQueue(QueuePlayerState state) {
    final item = state.item;
    if (item?.type != BaseItemKind.tvChannel) {
      _tune?.cancel();
      _tune = null;
      _askedId = null;
      channel.value = null;
      return;
    }

    if (item!.id != _tuned?.id) {
      _previous = _tuned;
      _askedId = item.id == _askedId ? null : _askedId;
    }
    _tuned = item;
    if (channel.value == null || !(_tune?.isActive ?? false)) {
      channel.value = item;
    }
  }

  void _onPlayback(PlaybackState state) {
    _pauseLimit?.cancel();
    if (state.isLive && state.phase == PlaybackPhase.paused) {
      // While paused, the server keeps the tuner and writes everything to its disk.
      _pauseLimit = Timer(livePauseLimit, () => unawaited(_playback.suspend()));
    }
  }
}
