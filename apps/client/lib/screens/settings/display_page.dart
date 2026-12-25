import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/setting_list.dart';
import '../../components/zoom_host.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../home_shell.dart';
import 'icon_page.dart';
import 'settings_page.dart';

/// Half past six in the evening shows the difference between the two clocks best.
final _exampleTime = DateTime(2000, 1, 1, 18, 30);

void openDisplaySettings(BuildContext context) =>
    openSettings(context, title: t('display'), rows: displayRows(context));

List<SettingRow> displayRows(BuildContext context) {
  final services = ServicesScope.of(context);
  final session = SessionScope.of(context);
  final preferences = session.preferences;
  final reading = preferences.reading;
  final zoom = services.zoomOf(session);
  return [
    if (languageNames.length > 1)
      SettingRow.choice(
        reading.language,
        label: t('language'),
        icon: AppIcons.language,
        choices: ['', ...languageNames.keys],
        describe: (language) => languageNames[language] ?? t('as_on_device'),
      ),
    SettingRow(
      label: t('display_size'),
      icon: AppIcons.textSize,
      setting: zoom,
      detail: () => ZoomHost.describe(zoom.value),
      onSelect: (context) => SettingRow.choose(
        context,
        zoom,
        label: t('display_size'),
        // A window may have another size by now.
        choices: ZoomHost.roomOf(context).choices(zoom.value),
        describe: ZoomHost.describe,
      ),
    ),
    SettingRow.choice(
      preferences.typeface,
      label: t('typeface'),
      icon: AppIcons.typeface,
      choices: Typeface.values,
      describe: (typeface) => t('typeface_${typeface.name}'),
    ),
    if (services.platform.iconChoice case final IconChoice choice) iconRow(choice),
    SettingRow.choice(
      reading.clock,
      label: t('clock_format'),
      icon: AppIcons.timer,
      choices: ClockFormat.values,
      describe: _describeClock,
    ),
    SettingRow.choice(
      reading.dates,
      label: t('date_format'),
      icon: AppIcons.date,
      choices: DateOrder.values,
      describe: (order) => order == DateOrder.automatic ? t('as_on_device') : formatDate(services.now(), order: order),
    ),
    // On any other TV this would only be a way to get the time wrong.
    if (services.clock.canSetTimeZone &&
        (services.clock.isDeviceLost || services.preferences.timeZone.value.isNotEmpty))
      SettingRow.choice(
        services.preferences.timeZone,
        label: t('time_zone'),
        icon: AppIcons.world,
        choices: ['', ...timeZones.keys],
        describe: (name) => name.isEmpty ? t('as_on_device') : t('zone_$name'),
      ),
    if (!HomeShell.hasBar(context))
      SettingRow.flag(preferences.hasClock, label: t('clock_shown'), icon: AppIcons.schedule),
    SettingRow.flag(preferences.hasBackdrops, label: t('backdrops'), icon: AppIcons.photo),
    SettingRow.flag(preferences.hasThemeSongs, label: t('theme_songs'), icon: AppIcons.music),
    SettingRow.flag(preferences.hasThemeVideos, label: t('theme_videos'), icon: AppIcons.trailer),
    if (session.profile.canChange)
      SettingRow.flag(
        session.profile.configured('DisplayMissingEpisodes', initial: false),
        label: t('missing_episodes'),
        icon: AppIcons.visibility,
      ),
    SettingRow.flag(session.profile.showsEpisodePictures, label: t('episode_pictures'), icon: AppIcons.movie),
  ];
}

String _describeClock(ClockFormat format) => switch (format) {
  ClockFormat.automatic => t('as_on_device'),
  ClockFormat.hours24 || ClockFormat.hours12 => formatTime(_exampleTime, is24Hour: format == ClockFormat.hours24),
};
