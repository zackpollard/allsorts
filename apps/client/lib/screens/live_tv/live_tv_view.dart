import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/tabbed_view.dart';
import '../../i18n.dart';
import '../../scope.dart';
import 'channels_view.dart';
import 'guide_view.dart';
import 'live_shelves.dart';
import 'schedule_view.dart';
import 'series_rules_view.dart';

extension LiveTvTabLabel on LiveTvTab {
  String get label => switch (this) {
    LiveTvTab.guide => t('guide'),
    LiveTvTab.programmes => t('programmes'),
    LiveTvTab.channels => t('channels'),
    LiveTvTab.recordings => t('recordings'),
    LiveTvTab.schedule => t('schedule'),
    LiveTvTab.series => t('recording_series'),
  };
}

/// Everything about television under the tab of its library.
class LiveTvView extends StatelessWidget {
  const LiveTvView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => TabbedView(
    focusNode: focusNode,
    initialId: SessionScope.of(context).liveTv.settings.landing.value.id,
    tabs: [
      for (final tab in LiveTvTab.values) ViewTab(id: tab.id, label: tab.label, builder: (node) => _build(tab, node)),
    ],
  );

  Widget _build(LiveTvTab tab, FocusNode node) => switch (tab) {
    LiveTvTab.guide => GuideView(focusNode: node),
    LiveTvTab.programmes => LiveShelves(
      list: (liveTv) => liveTv.getProgrammeShelves(),
      emptyMessage: t('programmes_empty'),
      focusNode: node,
    ),
    LiveTvTab.channels => ChannelsView(focusNode: node),
    LiveTvTab.recordings => LiveShelves(
      list: (liveTv) => liveTv.getRecordingShelves(),
      emptyMessage: t('recordings_empty'),
      focusNode: node,
    ),
    LiveTvTab.schedule => ScheduleView(focusNode: node),
    LiveTvTab.series => SeriesRulesView(focusNode: node),
  };
}
