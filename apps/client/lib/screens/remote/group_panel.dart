import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../components/toasts.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';

/// What has to do with the group itself. The newest of these is the one that counts.
const groupSubject = 'group';

/// Watching together: the groups to join, or the one this device is in.
Future<void> openGroups(BuildContext context) => showPanel<void>(
  context,
  title: t('watch_together'),
  builder: (context) => Observe(
    SessionScope.of(context).syncPlay.group,
    builder: (context, group) => group == null ? const _Groups() : _OwnGroup(group: group),
  ),
);

String describeActivity(GroupStateType? activity) => switch (activity) {
  GroupStateType.playing => t('group_playing'),
  GroupStateType.paused => t('group_paused'),
  GroupStateType.waiting => t('group_waiting'),
  _ => t('group_idle'),
};

enum _Choice { join, create, comeBack, leave, settings }

class _Groups extends StatefulWidget {
  const _Groups();

  @override
  State<_Groups> createState() => _GroupsState();
}

class _GroupsState extends State<_Groups> {
  /// The server does not tell when a group begins or ends.
  final _looks = Observable(0);
  late final Timer _refresh;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(groupRefresh, (_) => _looks.value++);
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  void _choose((_Choice, String?) choice) {
    final (what, groupId) = choice;
    if (what == _Choice.settings) {
      return _openSettings(context);
    }

    final Session(:syncPlay, :account) = SessionScope.of(context);
    ServicesScope.of(context).toasts.show(Toast(t('group_joining'), icon: AppIcons.group, subject: groupSubject));
    // First, because joining can bring up a video.
    Navigator.of(context).pop();
    unawaited(groupId == null ? syncPlay.create(t('group_name', {'name': account.userName})) : syncPlay.join(groupId));
  }

  @override
  Widget build(BuildContext context) {
    final Session(:syncPlay) = SessionScope.of(context);
    return LoadView(
      load: syncPlay.getGroups,
      reloadOn: _looks,
      builder: (context, groups) => _Page(
        text: groups.isNotEmpty ? null : t(syncPlay.canCreate ? 'groups_none_yet' : 'groups_none'),
        onSelect: _choose,
        options: [
          for (final group in groups)
            Option(
              value: (_Choice.join, group.groupId),
              label: group.groupName ?? '',
              detail: [describeActivity(group.state), ...group.participants].join('  ·  '),
              icon: AppIcons.group,
            ),
          if (syncPlay.canCreate)
            Option(
              value: (_Choice.create, null),
              label: t('group_new'),
              detail: t('group_new_detail'),
              icon: AppIcons.add,
            ),
          Option(value: (_Choice.settings, null), label: t('settings'), icon: AppIcons.settings),
        ],
      ),
    );
  }
}

class _OwnGroup extends StatelessWidget {
  const _OwnGroup({required this.group});

  final Group group;

  void _choose(BuildContext context, _Choice choice) {
    if (choice == _Choice.settings) {
      return _openSettings(context);
    }

    final Session(:syncPlay) = SessionScope.of(context);
    Navigator.of(context).pop();
    choice == _Choice.leave ? unawaited(syncPlay.leave()) : syncPlay.comeBack();
  }

  @override
  Widget build(BuildContext context) {
    final Session(:syncPlay) = SessionScope.of(context);
    return Observe(
      syncPlay.isAside,
      builder: (context, isAside) => _Page(
        heading: group.name,
        text: [
          group.members.join(', '),
          if (group.isLost)
            t('group_lost')
          else
            group.activity == GroupStateType.idle ? t('group_idle_help') : describeActivity(group.activity),
        ].join('\n'),
        onSelect: (choice) => _choose(context, choice),
        options: [
          if (isAside) Option(value: _Choice.comeBack, label: t('group_come_back'), icon: AppIcons.play),
          Option(value: _Choice.leave, label: t('group_leave'), icon: AppIcons.signOut),
          Option(value: _Choice.settings, label: t('settings'), icon: AppIcons.settings),
        ],
      ),
    );
  }
}

void _openSettings(BuildContext context) => unawaited(
  showPanel<void>(
    context,
    title: t('settings'),
    builder: (context) => SettingList(rows: _settingRows(SessionScope.of(context).syncPlay.settings)),
  ),
);

/// What someone may be off by before the picture skips, and how late speakers can be, in milliseconds.
const _tolerances = [500, 1000, 2000, 3000, 5000];
const _delays = [0, 50, 100, 150, 200, 250, 300, 400, 500];

List<SettingRow> _settingRows(GroupSettings settings) => [
  SettingRow.flag(settings.isCatchingUp, label: t('group_catch_up'), icon: AppIcons.next),
  SettingRow.choice(
    settings.catchUpAfter,
    label: t('group_catch_up_after'),
    icon: AppIcons.timer,
    choices: _tolerances,
    describe: (milliseconds) => milliseconds < 1000 ? t('half_second') : plural('seconds', milliseconds ~/ 1000),
  ),
  SettingRow.choice(
    settings.lead,
    label: t('group_lead'),
    icon: AppIcons.volume,
    choices: _delays,
    describe: (milliseconds) => milliseconds == 0 ? t('off') : t('milliseconds', {'count': milliseconds}),
  ),
  SettingRow.flag(settings.isWaitedFor, label: t('group_waits'), icon: AppIcons.pause),
];

/// Something to read above the choices.
class _Page<T> extends StatelessWidget {
  const _Page({required this.options, required this.onSelect, this.heading, this.text});

  final String? heading;
  final String? text;
  final List<Option<T>> options;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (heading != null || text != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              if (heading case final String heading)
                Text(heading, style: TextStyles.heading, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (text case final String text)
                Text(
                  text,
                  style: TextStyles.body.copyWith(color: Palette.textMuted),
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
      Expanded(
        child: OptionList(isAutofocused: true, options: options, onSelect: (option) => onSelect(option.value)),
      ),
    ],
  );
}
