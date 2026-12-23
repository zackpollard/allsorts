import 'package:core/core.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import 'toasts.dart';

Toast newVolumeToast(PlaybackVolume volume, {Duration duration = noticeDuration}) => Toast(
  volume.isMuted ? t('volume_muted') : t('volume_level', {'level': volume.level}),
  icon: volume.isMuted ? AppIcons.muted : AppIcons.volume,
  subject: 'volume',
  duration: duration,
);

/// Turns the sound of what plays off or on, and says so.
void toggleMute(Services services, QueuePlayer player) {
  player.toggleMute();
  services.toasts.show(newVolumeToast(player.playback.volume.value, duration: signDuration));
}
