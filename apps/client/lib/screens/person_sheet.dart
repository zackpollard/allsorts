import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/card_row.dart';
import '../components/face.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/panel.dart';
import '../components/room.dart';
import '../components/room_text.dart';
import '../components/section_column.dart';
import '../components/sheet.dart';
import '../components/spoken_heading.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'open_item.dart';
import 'people_screen.dart';
import 'remote/device_panel.dart';
import 'remote/group_panel.dart';
import 'downloads/here_link.dart';
import 'downloads/here_view.dart';
import 'settings/approve_device_screen.dart';
import 'settings/settings_view.dart';
import 'unnoted.dart';

/// What is about whoever is watching, and everyone else here within reach. Across the room it is a menu.
Future<void> openPersonMenu(BuildContext context) async {
  // What is on a page can change while this is open, such as when the server does not answer. What holds all pages stays
  // for as long as this person does.
  final pages = Navigator.of(context).context;
  if (!ServicesScope.of(context).platform.isNear) {
    return choosePerson(pages, more: [..._together(pages), ?_unnoted(pages)]);
  }

  final next = await Navigator.of(
    context,
  ).push(OverRoute<VoidCallback>((_) => _PersonSheet(pages: pages), from: context));
  if (pages.mounted) {
    next?.call();
  }
}

List<Option<VoidCallback>> _together(BuildContext context) {
  final Session(:syncPlay, :devices) = SessionScope.of(context);
  return [
    if (syncPlay.canJoin)
      Option(
        value: () => unawaited(openGroups(context)),
        label: t('watch_together'),
        detail: syncPlay.group.value?.name,
        icon: AppIcons.group,
      ),
    Option(
      value: () => unawaited(openDevices(context)),
      label: t('play_on'),
      detail: devices.current.value?.name,
      icon: AppIcons.cast,
    ),
  ];
}

Option<VoidCallback>? _unnoted(BuildContext context) {
  final session = SessionScope.of(context);
  return session.canGoUnnoted
      ? Option(
          value: () => switchUnnoted(context),
          label: t('unnoted'),
          detail: t(session.player.isUnnoted.value ? 'on' : 'off'),
          icon: AppIcons.visibilityOff,
        )
      : null;
}

/// Returns what comes next, once it is out of the way.
class _PersonSheet extends StatefulWidget {
  const _PersonSheet({required this.pages});

  /// Where what comes after it opens.
  final BuildContext pages;

  @override
  State<_PersonSheet> createState() => _PersonSheetState();
}

class _PersonSheetState extends State<_PersonSheet> {
  late final Session _session = SessionScope.of(context);
  late final AccountStore _accounts = ServicesScope.of(context).accounts;
  late final bool _hasOthers = _accounts.all.value.length > 1;
  late final bool _canScan = ServicesScope.of(context).platform.codeReader != null;

  /// What it takes to have everyone at the foot and something above them. Larger texts take that much more.
  static const _leastHeight = 360.0;

  /// From the top.
  final _stops = [for (var i = 0; i < 4; i++) FocusNode()];

  @override
  void dispose() {
    for (final stop in _stops) {
      stop.dispose();
    }
    super.dispose();
  }

  /// Whether everyone would leave next to no room above them if they stayed at the foot.
  bool get _isInOne =>
      Room.of(context).isLow || MediaQuery.heightOf(context) < _leastHeight * RoomText.growthOf(context);

  void _leaveFor(VoidCallback next) => Navigator.of(context).pop(next);

  void _openSettings() => unawaited(
    Navigator.of(widget.pages).push(
      screenRoute<void>(
        PlaceScreen(
          title: t('settings'),
          builder: (node) => SettingsView(focusNode: node),
        ),
      ),
    ),
  );

  void _managePeople() => unawaited(managePeople(widget.pages));

  void _select(Account? account) => switch (account) {
    null => _leaveFor(() => addPerson(widget.pages)),
    // They are here already.
    Account(:final id) when id == _session.account.id => Navigator.of(context).pop(),
    Account(isSignedOut: true) => _leaveFor(() => unawaited(switchTo(widget.pages, account))),
    _ => unawaited(switchTo(context, account)),
  };

  /// What does not see to a press itself is passed over, up or down.
  bool _onPress(RemotePress press) {
    final step = switch (press.key) {
      RemoteKey.up => -1,
      RemoteKey.down => 1,
      _ => 0,
    };
    final open = [
      for (final stop in _stops)
        if (stop.context != null) stop,
    ];
    final next = open.elementAtOrNull(max(0, open.indexWhere((stop) => stop.hasFocus) + step));
    if (step == 0 || next == null) {
      return false;
    }

    next.requestFocus();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final [settings, options, manage, faces] = _stops;
    return RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: Observe(
        _accounts.all,
        builder: (context, people) => Panel(
          title: people.where((other) => other.id == _session.account.id).firstOrNull?.userName ?? '',
          action: ButtonRow(
            focusNode: settings,
            isQuiet: true,
            actions: [
              RowAction(
                label: t('settings'),
                icon: AppIcons.settings,
                isIconOnly: true,
                onSelect: () => _leaveFor(_openSettings),
              ),
            ],
          ),
          foot: people.length > 1 && !_isInOne
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _Line(),
                    const SizedBox(height: 6),
                    _buildHeading(manage),
                    const SizedBox(height: 6),
                    _buildFaces(people, faces, isAutofocused: true),
                  ],
                )
              : null,
          child: people.length > 1 && _isInOne
              ? _buildInOne(people, options)
              : OptionList(
                  focusNode: options,
                  isAutofocused: !_hasOthers,
                  onSelect: (option) => _leaveFor(option.value),
                  options: _optionsFor(people),
                ),
        ),
      ),
    );
  }

  List<Option<VoidCallback>> _optionsFor(List<Account> people) => [
    ..._together(widget.pages).reversed,
    if (SessionScope.of(widget.pages).here case final PersonDownloads here)
      Option(
        value: () => openHere(widget.pages),
        label: t('on_this_device'),
        detail: describeHere(here),
        icon: AppIcons.downloaded,
      ),
    Option(
      value: () => unawaited(openDeviceApproval(widget.pages)),
      label: t('sign_in_tv'),
      detail: t(_canScan ? 'sign_in_tv_detail_camera' : 'sign_in_tv_detail'),
      icon: AppIcons.devices,
    ),
    ?_unnoted(widget.pages),
    if (people.length == 1) Option(value: () => addPerson(widget.pages), label: t('add_person'), icon: AppIcons.add),
  ];

  /// All of it scrolls as one. Everyone comes first, because that is what most people open it for, and without a heading,
  /// so that something of what follows is in sight.
  Widget _buildInOne(List<Account> people, FocusNode node) => SectionColumn(
    firstNode: node,
    sections: [
      Section.flowing(
        id: 'faces',
        builder: (node, {required isAutofocused}) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _buildFaces(people, node, isAutofocused: isAutofocused),
        ),
      ),
      Section.flowing(id: 'line', canFocus: false, builder: (_, {required isAutofocused}) => const _Line()),
      for (final option in [
        ..._optionsFor(people),
        Option(value: _managePeople, label: t('manage_people'), icon: AppIcons.person),
      ])
        optionSection(option, id: option.label, onSelect: () => _leaveFor(option.value)),
    ],
  );

  Widget _buildHeading(FocusNode node) => Row(
    children: [
      Expanded(
        child: Padding(
          padding: EdgeInsetsDirectional.only(start: _Line.insetIn(context)),
          child: SpokenHeading(child: Text(t('people_title'), style: TextStyles.heading)),
        ),
      ),
      ButtonRow(
        focusNode: node,
        isQuiet: true,
        actions: [RowAction(label: t('manage'), onSelect: () => _leaveFor(_managePeople))],
      ),
    ],
  );

  Widget _buildFaces(List<Account> people, FocusNode node, {required bool isAutofocused}) {
    final hasServers = people.map((account) => account.serverId).toSet().length > 1;
    return LayoutBuilder(
      builder: (context, room) => CardRow(
        focusNode: node,
        isAutofocused: isAutofocused,
        margins: EdgeInsetsDirectional.zero,
        count: people.length + 1,
        extent: Face.widthIn(room.maxWidth, count: people.length + 1),
        height: Face.heightOf(
          context,
          hasDetails: people.any((account) => _detailOf(account, hasServers: hasServers) != null),
        ),
        // Whoever opens this with the keys wants somebody else.
        initialIndex: people.indexWhere((account) => account.id != _session.account.id),
        idOf: (index) => people.elementAtOrNull(index)?.id ?? '',
        onSelect: (index) => _select(people.elementAtOrNull(index)),
        builder: (context, index, {required isFocused}) => switch (people.elementAtOrNull(index)) {
          final Account account => Face(
            name: account.userName,
            detail: _detailOf(account, hasServers: hasServers),
            isLocked: account.pin != null,
            isHere: account.id == _session.account.id,
            isFocused: isFocused,
            picture: Avatar(account: account, size: Face.small),
          ),
          null => Face(name: t('add'), isFocused: isFocused, picture: const _Plus()),
        },
      ),
    );
  }

  static String? _detailOf(Account account, {required bool hasServers}) =>
      account.isSignedOut ? t('signed_out') : (hasServers ? account.serverName : null);
}

/// Between those who are here and what is about one of them.
class _Line extends StatelessWidget {
  const _Line();

  /// A sheet has some of it around its foot already.
  static double insetIn(BuildContext context) => Room.of(context).isNarrow ? OptionRow.inset / 2 : OptionRow.inset;

  @override
  Widget build(BuildContext context) => Container(
    height: 1,
    margin: EdgeInsets.symmetric(horizontal: insetIn(context)),
    color: Palette.surfaceRaised,
  );
}

class _Plus extends StatelessWidget {
  const _Plus();

  @override
  Widget build(BuildContext context) => Container(
    width: Face.small,
    height: Face.small,
    decoration: const BoxDecoration(color: Palette.surfaceRaised, shape: BoxShape.circle),
    child: const Icon(AppIcons.add, size: 26, color: Palette.text),
  );
}
