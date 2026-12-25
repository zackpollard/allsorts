import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/card_row.dart';
import '../components/focus_frame.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/panel.dart';
import '../components/room.dart';
import '../components/room_text.dart';
import '../components/section_column.dart';
import '../components/sheet.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'open_item.dart';
import 'people_screen.dart';
import 'remote/device_panel.dart';
import 'remote/group_panel.dart';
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
    Option(
      value: () => unawaited(openDeviceApproval(widget.pages)),
      label: t('sign_in_tv'),
      detail: t('sign_in_tv_detail'),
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
          child: Text(t('people_title'), style: TextStyles.heading),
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
        extent: _Face.widthIn(room.maxWidth, count: people.length + 1),
        height: _Face.heightOf(
          context,
          hasDetails: people.any((account) => _detailOf(account, hasServers: hasServers) != null),
        ),
        // Whoever opens this with the keys wants somebody else.
        initialIndex: people.indexWhere((account) => account.id != _session.account.id),
        idOf: (index) => people.elementAtOrNull(index)?.id ?? '',
        onSelect: (index) => _select(people.elementAtOrNull(index)),
        builder: (context, index, {required isFocused}) => switch (people.elementAtOrNull(index)) {
          final Account account => _Face(
            name: account.userName,
            detail: _detailOf(account, hasServers: hasServers),
            isLocked: account.pin != null,
            isHere: account.id == _session.account.id,
            isFocused: isFocused,
            picture: Avatar(account: account, size: _Face.size),
          ),
          null => _Face(name: t('add'), isFocused: isFocused, picture: const _Plus()),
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

/// Someone who can be chosen, with their name.
class _Face extends StatelessWidget {
  const _Face({
    required this.name,
    required this.picture,
    required this.isFocused,
    this.detail,
    this.isLocked = false,
    this.isHere = false,
  });

  static const size = 56.0;

  /// Between a face and what is around it.
  static const _ring = 5.0;
  static const _nameHeight = 20.0;

  /// So many are in sight. The one that is only half there says that there are more.
  static const _most = 5;

  final String name;
  final String? detail;
  final Widget picture;

  /// Whether they have a PIN.
  final bool isLocked;

  /// Whether it is who is watching.
  final bool isHere;
  final bool isFocused;

  static double widthIn(double room, {required int count}) =>
      (room / (count > _most ? _most - 0.5 : _most)).clamp(size + 2, 96);

  static double heightOf(BuildContext context, {required bool hasDetails}) =>
      size + 2 * _ring + 6 + _nameHeight * (hasDetails ? 2 : 1) * RoomText.growthOf(context);

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isHere,
    child: SizedBox(
      width: double.infinity,
      child: Column(
        children: [
          Container(
            width: size + 2 * _ring,
            height: size + 2 * _ring,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: isHere ? Border.all(color: Palette.accent, width: 2) : null,
            ),
            child: FocusFrame(isFocused: isFocused, radius: size / 2, child: picture),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [
              if (isLocked) const Icon(AppIcons.lock, size: 13, color: Palette.textMuted),
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyles.small.copyWith(
                    color: isHere || isFocused ? Palette.text : null,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (detail case final String detail)
            Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.small),
        ],
      ),
    ),
  );
}

class _Plus extends StatelessWidget {
  const _Plus();

  @override
  Widget build(BuildContext context) => Container(
    width: _Face.size,
    height: _Face.size,
    decoration: const BoxDecoration(color: Palette.surfaceRaised, shape: BoxShape.circle),
    child: const Icon(AppIcons.add, size: 26, color: Palette.text),
  );
}
