import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../scope.dart';
import 'live_tv_view.dart';

/// The order of the channels, and what is said about programmes. The official apps go by the same settings.
Future<void> showGuideSettings(BuildContext context) {
  final session = SessionScope.of(context);
  final settings = session.liveTv.settings;
  return showPanel<void>(
    context,
    title: t('guide_settings'),
    builder: (_) => SettingList(
      rows: [
        SettingRow.choice(
          settings.order,
          label: t('channel_order'),
          choices: ChannelOrder.values,
          describe: (order) => switch (order) {
            ChannelOrder.number => t('channel_order_number'),
            ChannelOrder.recent => t('channel_order_recent'),
          },
        ),
        SettingRow.flag(settings.hasFavoritesFirst, label: t('channel_favorites_first')),
        SettingRow.flag(settings.isColored, label: t('guide_colors')),
        SettingRow.flag(settings.isLiveShown, label: t('guide_badge_live')),
        SettingRow.flag(settings.isNewShown, label: t('guide_badge_new')),
        SettingRow.flag(settings.isPremiereShown, label: t('guide_badge_premiere')),
        SettingRow.flag(settings.isRepeatShown, label: t('guide_badge_repeat')),
        SettingRow.flag(settings.isHdShown, label: t('guide_badge_hd')),
        SettingRow.choice(
          session.liveTv.settings.landing,
          label: t('live_tv_opens_on'),
          choices: LiveTvTab.values,
          describe: (tab) => tab.label,
        ),
      ],
    ),
  );
}
