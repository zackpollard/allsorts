import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import 'display_page.dart';
import 'profile_page.dart';
import 'screensaver_page.dart';
import 'settings_page.dart';

/// The settings, as pages about one subject each.
class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        width: SettingsPage.width,
        padding: const EdgeInsets.only(top: 120),
        // Whoever adds a page puts it where people would look: the person, what they see, what they
        // play, then the TV and the server.
        child: SettingList(
          focusNode: focusNode,
          rows: [
            SettingRow(
              label: t('profile'),
              detail: () => t('profile_detail'),
              icon: AppIcons.person,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const ProfilePage())),
            ),
            SettingRow(
              label: t('display'),
              detail: () => t('display_detail'),
              icon: AppIcons.display,
              onSelect: openDisplaySettings,
            ),
            SettingRow(
              label: t('playback'),
              detail: () => t('playback_detail'),
              icon: AppIcons.play,
              onSelect: _openPlayback,
            ),
            SettingRow(
              label: t('screensaver'),
              detail: () => t('screensaver_detail'),
              icon: AppIcons.screensaver,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const ScreensaverPage())),
            ),
            SettingRow(
              label: '${t('about')} $appName',
              detail: () => t('about_version', {'version': appVersion, 'device': services.platform.deviceName}),
              icon: AppIcons.star,
              onSelect: (_) {},
            ),
          ],
        ),
      ),
    );
  }

  void _openPlayback(BuildContext context) => openSettings(
    context,
    title: t('playback'),
    rows: [
      SettingRow.choice(
        ServicesScope.of(context).preferences.maxBitrate,
        label: t('quality'),
        icon: AppIcons.quality,
        choices: qualityChoices,
        describe: describeQuality,
      ),
      SettingRow.flag(SessionScope.of(context).preferences.isAutoplayOn, label: t('autoplay'), icon: AppIcons.next),
    ],
  );
}

/// Null plays the best the device can.
final qualityChoices = <int?>[null, ...qualitySteps.skip(1)];

/// Returns null when dismissed, and a null value for the best quality.
Future<({int? value})?> chooseQuality(BuildContext context, int? current) async {
  final choice = await showOptions(
    context,
    title: t('quality'),
    selected: (value: current),
    options: [for (final step in qualityChoices) Option(value: (value: step), label: describeQuality(step))],
  );
  return choice?.value;
}

String describeQuality(int? maxBitrate) =>
    maxBitrate == null ? t('best_quality') : t('quality_mbps', {'rate': maxBitrate ~/ 1000000});
