import 'package:jellyfin_api/jellyfin_api.dart';

import 'play_queue.dart';
import 'playback.dart';

/// Takes what the viewer asks for in place of the player here, such as a group watching together
/// or another device. None of these throw: whoever directs also tells what went wrong.
abstract interface class PlaybackDirector {
  /// When shuffled, the one to start with stays the first.
  Future<void> play(
    List<BaseItemDto> items, {
    required int start,
    required Duration from,
    required TrackChoice tracks,
    required bool isShuffled,
  });

  Future<void> unpause();

  Future<void> pause();

  Future<void> seekTo(Duration position);

  Future<void> goTo(QueueEntry entry);

  /// What played here has come to its end.
  Future<void> onEnded();

  Future<void> add(List<BaseItemDto> items, {required bool isNext});

  Future<void> remove(String entryId);

  /// Takes everything but the current one out of the queue.
  Future<void> keepCurrent();

  Future<void> move(String entryId, int to);

  Future<void> setRepeat(RepeatMode repeat);

  Future<void> setOrder(PlaybackOrder order);
}
