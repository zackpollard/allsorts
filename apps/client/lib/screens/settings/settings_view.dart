import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import 'settings_page.dart';

/// The settings, starting with the ones people change most.
class SettingsView extends StatelessWidget {
  const SettingsView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    final session = SessionScope.of(context);
    return Center(
      child: Container(
        width: SettingsPage.width,
        padding: const EdgeInsets.only(top: 110),
        child: SettingList(
          focusNode: focusNode,
          rows: [
            SettingRow.choice(
              services.preferences.maxBitrate,
              label: t('quality'),
              icon: AppIcons.quality,
              choices: qualityChoices,
              describe: describeQuality,
            ),
            SettingRow.flag(session.preferences.isAutoplayOn, label: t('autoplay'), icon: AppIcons.next),
            SettingRow.flag(services.preferences.isAskingWho, label: t('ask_who'), icon: AppIcons.group),
            SettingRow(
              label: t('sign_out'),
              detail: () => '${session.account.userName}, ${session.account.serverName}',
              icon: AppIcons.signOut,
              onSelect: (_) => services.signOut(session.account),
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
