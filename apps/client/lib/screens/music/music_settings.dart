import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../settings/playback_settings.dart';
import '../settings/settings_page.dart';

/// How music sounds.
void openMusicSettings(BuildContext context) => openSettings(context, title: t('music'), rows: musicRows(context));

List<SettingRow> musicRows(BuildContext context) {
  final Services(:platform, preferences: device) = ServicesScope.of(context);
  final session = SessionScope.of(context);
  final canConvert = session.profile.policy?.enableAudioPlaybackTranscoding ?? true;
  return [
    SettingRow.choice(
      session.preferences.loudness,
      label: t('loudness'),
      icon: AppIcons.volume,
      choices: Loudness.values,
      describe: (loudness) => switch (loudness) {
        Loudness.off => t('off'),
        Loudness.song => t('loudness_song'),
        Loudness.album => t('loudness_album'),
      },
    ),
    // Anything but the best is converted by the server, which not everyone may ask of it.
    if (canConvert) ...[
      qualityRow(device.musicQuality, label: t('music_quality'), steps: musicQualitySteps),
      if (platform.network != null)
        qualityRow(
          device.musicQualityCostly,
          label: t('quality_costly'),
          steps: musicQualitySteps,
          mostByItself: mostCostlyMusicBitrate,
        ),
    ],
    SettingRow.flag(session.preferences.isShowingLyrics, label: t('lyrics_shown'), icon: AppIcons.lyrics),
  ];
}
