import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../music/music_facts.dart';
import '../playback/play_queue.dart';
import '../playback/player.dart';
import 'media_controls.dart';
import 'remote_player.dart';

/// Another device as the [MediaControls] of this one have it.
extension OtherControls on RemotePlayer {
  OtherLoudness? get loudness => can(GeneralCommandType.setVolume)
      ? (level: volume.clamp(0, PlaybackVolume.highest), isMuted: playState.isMuted ?? false)
      : null;

  /// Whether anything comes after what is on. Where nobody knows the queue, an episode or a song mostly has others around it.
  bool get hasNext =>
      isChannel ? can(GeneralCommandType.channelUp) : queue.value.index + 1 < queue.value.items.length || _hasUnknown;

  /// Going back to its start is what this does first in music.
  bool get hasPrevious =>
      isChannel ? can(GeneralCommandType.channelDown) : queue.value.index > 0 || item!.isHeard || _hasUnknown;

  bool get _hasUnknown => !queue.value.isWhole && (item!.isHeard || item!.type == BaseItemKind.episode);

  bool get canSeek => (playState.canSeek ?? false) && duration > Duration.zero;

  /// Null where it cannot be changed from here, or there is nothing to mix.
  bool? get isShuffled =>
      item!.isSong && can(GeneralCommandType.setShuffleQueue) ? playState.playbackOrder == PlaybackOrder.shuffle : null;

  /// Null where it cannot be changed from here, or nobody repeats anything.
  RepeatMode? get repeat =>
      item!.isSong && can(GeneralCommandType.setRepeatMode) ? playState.repeatMode ?? RepeatMode.repeatNone : null;

  /// Does there what somebody pressed on the controls or the keys of this device, as far as there is anything to do.
  Future<void> answer(ControlRequest request) async => await switch (request) {
    ControlPress(:final button) => switch (button) {
      ControlButton.play => unpause(),
      ControlButton.pause => pause(),
      ControlButton.playPause => togglePause(),
      ControlButton.stop => stop(),
      ControlButton.next => hasNext ? next() : null,
      ControlButton.previous => hasPrevious ? previous() : null,
      ControlButton.shuffle => setOrder(isShuffled! ? PlaybackOrder.defaultValue : PlaybackOrder.shuffle),
      ControlButton.repeat => setRepeat(repeat!.after),
      ControlButton.favorite => null,
    },
    ControlSkip(:final by) => canSeek ? seekBy(by) : null,
    ControlSeek(:final to) => canSeek ? seekTo(to) : null,
    ControlVolume(:final volume) => setVolume((volume * PlaybackVolume.highest).round()),
    ControlVolumeStep(:final isLouder) => changeVolume(isLouder ? volumeStep : -volumeStep),
    ControlMute(:final isMuted) => isMuted == loudness!.isMuted ? null : toggleMute(),
    ControlSpeed() || ControlEntry() => null,
  };
}
