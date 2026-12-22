import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/setting_list.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import 'about_page.dart';
import '../music/music_settings.dart';
import 'display_page.dart';
import 'home_settings.dart';
import 'playback_settings.dart';
import 'profile_page.dart';
import 'screensaver_page.dart';
import 'server_page.dart';
import 'settings_page.dart';
import 'subtitle_settings.dart';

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
              label: t('home'),
              detail: () => t('home_detail'),
              icon: AppIcons.home,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const HomeSettings())),
            ),
            SettingRow(
              label: t('playback'),
              detail: () => t('playback_detail'),
              icon: AppIcons.play,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const PlaybackSettings())),
            ),
            SettingRow(
              label: t('subtitles'),
              detail: () => t('subtitles_detail'),
              icon: AppIcons.subtitles,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const SubtitleSettings())),
            ),
            SettingRow(
              label: t('music'),
              detail: () => t('music_detail'),
              icon: AppIcons.music,
              onSelect: openMusicSettings,
            ),
            SettingRow(
              label: t('screensaver'),
              detail: () => t('screensaver_detail'),
              icon: AppIcons.screensaver,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const ScreensaverPage())),
            ),
            SettingRow(
              label: t('server'),
              detail: () => SessionScope.of(context).account.serverName,
              icon: AppIcons.server,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const ServerPage())),
            ),
            SettingRow(
              label: '${t('about')} $appName',
              detail: () => t('about_version', {'version': appVersion, 'device': services.platform.deviceName}),
              icon: AppIcons.star,
              onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const AboutPage())),
            ),
          ],
        ),
      ),
    );
  }
}
