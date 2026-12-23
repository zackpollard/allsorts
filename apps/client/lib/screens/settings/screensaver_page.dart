import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import 'settings_page.dart';

class ScreensaverPage extends StatelessWidget {
  const ScreensaverPage({super.key});

  static const _minutes = [1, 2, 5, 10, 20, 30];
  static const _seconds = [10, 30, 60, 300];
  static const _brightnesses = [100, 60, 30];

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    final preferences = services.preferences;
    return Observe(
      preferences.screensaver,
      builder: (context, kind) => SettingsPage(
        title: t('screensaver'),
        rows: [
          SettingRow.choice(
            preferences.screensaver,
            label: t('screensaver_kind'),
            icon: AppIcons.screensaver,
            choices: ScreensaverKind.values,
            describe: (kind) => switch (kind) {
              ScreensaverKind.pictures => t('screensaver_pictures'),
              ScreensaverKind.clock => t('screensaver_clock'),
              ScreensaverKind.black => t('screensaver_black'),
              ScreensaverKind.off => t('screensaver_off'),
            },
          ),
          if (kind != ScreensaverKind.off)
            SettingRow.choice(
              preferences.screensaverMinutes,
              label: t('screensaver_after'),
              icon: AppIcons.timer,
              choices: _minutes,
              describe: (minutes) => plural('minutes', minutes),
            ),
          // Whoever sits at a desk can turn down the screen itself.
          if (!services.platform.isAtDesk && (kind == ScreensaverKind.pictures || kind == ScreensaverKind.clock))
            SettingRow.choice(
              preferences.screensaverBrightness,
              label: t('brightness'),
              icon: AppIcons.brightness,
              choices: _brightnesses,
              describe: (brightness) => '$brightness %',
            ),
          if (kind == ScreensaverKind.pictures) ...[
            SettingRow.choice(
              preferences.screensaverSeconds,
              label: t('screensaver_every'),
              icon: AppIcons.slideshow,
              choices: _seconds,
              describe: _describeSeconds,
            ),
            SettingRow.flag(
              preferences.isScreensaverForAllAges,
              label: t('screensaver_all_ages'),
              icon: AppIcons.group,
            ),
          ],
          if (kind != ScreensaverKind.off)
            SettingRow(label: t('screensaver_now'), icon: AppIcons.play, onSelect: (_) => services.idle.rest()),
        ],
      ),
    );
  }
}

String _describeSeconds(int seconds) => seconds < 60 ? plural('seconds', seconds) : plural('minutes', seconds ~/ 60);
