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

  /// From the top.
  final _stops = [for (var i = 0; i < 4; i++) FocusNode()];

  @override
  void dispose() {
    for (final stop in _stops) {
      stop.dispose();
    }
    super.dispose();
  }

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
          foot: people.length > 1 ? _buildPeople(people, manage: manage, faces: faces) : null,
          child: OptionList(
            focusNode: options,
            isAutofocused: !_hasOthers,
            onSelect: (option) => _leaveFor(option.value),
            options: [
              ..._together(widget.pages).reversed,
              Option(
                value: () => unawaited(openDeviceApproval(widget.pages)),
                label: t('sign_in_tv'),
                detail: t('sign_in_tv_detail'),
                icon: AppIcons.devices,
              ),
              ?_unnoted(widget.pages),
              if (people.length == 1)
                Option(value: () => addPerson(widget.pages), label: t('add_person'), icon: AppIcons.add),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPeople(List<Account> people, {required FocusNode manage, required FocusNode faces}) {
    final hasServers = people.map((account) => account.serverId).toSet().length > 1;
    // A sheet has some of it around its foot already.
    final inset = Room.of(context).isNarrow ? OptionRow.inset / 2 : OptionRow.inset;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 1,
          margin: EdgeInsets.symmetric(horizontal: inset),
          color: Palette.surfaceRaised,
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: EdgeInsetsDirectional.only(start: inset),
                child: Text(t('people_title'), style: TextStyles.heading),
              ),
            ),
            ButtonRow(
              focusNode: manage,
              isQuiet: true,
              actions: [
                RowAction(label: t('manage'), onSelect: () => _leaveFor(() => unawaited(managePeople(widget.pages)))),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, room) => CardRow(
            focusNode: faces,
            isAutofocused: true,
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
        ),
      ],
    );
  }

  static String? _detailOf(Account account, {required bool hasServers}) =>
      account.isSignedOut ? t('signed_out') : (hasServers ? account.serverName : null);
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
