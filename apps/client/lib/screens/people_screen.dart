import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/card_row.dart';
import '../components/dialog.dart';
import '../components/focus_frame.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/pressable.dart';
import '../components/room.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../scope.dart';
import '../theme.dart';
import 'connect_screen.dart';
import 'find_server.dart';
import 'pin_screen.dart';
import 'remote/device_panel.dart';
import 'remote/group_panel.dart';
import 'unnoted.dart';

/// The menu of whoever is watching, with what people do together.
Future<void> openPersonMenu(BuildContext context) {
  final session = SessionScope.of(context);
  final Session(:syncPlay, :devices) = session;
  return choosePerson(
    context,
    more: [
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
      if (session.canGoUnnoted)
        Option(
          value: () => switchUnnoted(context),
          label: t('unnoted'),
          detail: t(session.player.isUnnoted.value ? 'on' : 'off'),
          icon: AppIcons.visibilityOff,
        ),
    ],
  );
}

/// Lets someone change who is using the app. The other people come first, because that is what this menu is for.
/// [onChoice] is called before anything takes the place of what is on the screen.
Future<void> choosePerson(
  BuildContext context, {
  List<Option<VoidCallback>> more = const [],
  VoidCallback? onChoice,
}) async {
  final active = SessionScope.of(context).account;
  final others = ServicesScope.of(context).accounts.all.value.where((account) => account.id != active.id);
  final choice = await showOptions(
    context,
    title: active.userName,
    options: [
      for (final account in others)
        Option(
          value: () => unawaited(switchTo(context, account)),
          label: account.userName,
          detail: account.isSignedOut ? t('signed_out') : account.serverName,
          picture: Avatar(account: account, size: Avatar.inList),
        ),
      ...more,
      Option(value: () => addPerson(context), label: t('add_person'), icon: AppIcons.add),
      Option(value: () => unawaited(managePeople(context)), label: t('manage_people'), icon: AppIcons.person),
    ],
  );
  if (choice != null && context.mounted) {
    onChoice?.call();
    choice.value();
  }
}

/// Changes who is using the app, asking for their PIN if they have one. Someone the server has signed
/// out signs in again first.
Future<void> switchTo(BuildContext context, Account account) async {
  if (account.isSignedOut) {
    return signInOnServerOf(context, account, person: account);
  }

  final accounts = ServicesScope.of(context).accounts;
  final pin = account.pin;
  final entered = pin == null
      ? null
      : await enterPin(context, title: t('pin_for', {'name': account.userName}), accepts: (typed) => typed == pin);
  if (pin != entered) {
    return;
  }

  final isAsked = accounts.question.value != null;
  if (accounts.active.value?.id == account.id && !isAsked && context.mounted) {
    return Navigator.of(context).pop();
  }

  await accounts.activate(account);
}

/// Shows everyone. That looks like the question at the start, so whoever has a PIN is out until they enter it again.
/// Anyone else can go back to where they were.
Future<void> managePeople(BuildContext context) {
  final accounts = ServicesScope.of(context).accounts;
  return accounts.find(accounts.active.value?.id)?.pin == null
      ? Navigator.of(context).push(screenRoute<void>(const PeopleScreen(), hasPerson: false))
      : accounts.activate(null);
}

void addPerson(BuildContext context) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(const ConnectScreen(), hasPerson: false)));

/// Asks who is watching, and is the place to add, protect and remove people.
class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  late final AccountStore _accounts = ServicesScope.of(context).accounts;
  late int _index = _accounts.all.value.indexWhere((account) => account.id == _accounts.last?.id);
  final _people = FocusNode();
  final _actions = FocusNode();

  /// At a desk each person has a menu, because nobody can see whose buttons those below them are.
  late final bool _hasMenus = ServicesScope.of(context).platform.isNear;

  /// Whether the highlight is on the button of the person for that menu.
  bool _isOnMore = false;

  /// How often Tab has moved the highlight.
  int _tabs = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _askForPin() : null);
  }

  /// There is only one person it can be. Whoever is somebody else goes back from there.
  void _askForPin() {
    if (_accounts.question.value == WatcherQuestion.pin) {
      unawaited(switchTo(context, _accounts.active.value!));
    }
  }

  @override
  void dispose() {
    _people.dispose();
    _actions.dispose();
    super.dispose();
  }

  Future<void> _setPin(Account account) async {
    if (!await _isAllowed(account) || !mounted) {
      return;
    }

    final pin = await enterPin(context, title: t('pin_choose', {'name': account.userName}));
    if (pin == null || !mounted) {
      return;
    }

    final repeated = await enterPin(context, title: t('pin_repeat'), accepts: (typed) => typed == pin);
    if (repeated != null) {
      await _accounts.update(account, (known) => known.copyWith(pin: () => pin));
    }
  }

  Future<void> _clearPin(Account account) async {
    if (await _isAllowed(account)) {
      _people.requestFocus();
      await _accounts.update(account, (known) => known.copyWith(pin: () => null));
    }
  }

  /// Whoever is gone can be added again without a password if they have none, so their PIN counts here
  /// too. Once the server has signed them out, someone who forgot it must still be able to go.
  Future<void> _remove(Account account) async {
    final isSure = account.pin == null || account.isSignedOut
        ? await confirm(context, question: t('remove_question', {'name': account.userName}), yes: t('remove'))
        : await _isAllowed(account);
    if (isSure && mounted) {
      _people.requestFocus();
      final session = SessionScope.maybeOf(context);
      await (session?.account.id == account.id ? session!.signOut() : ServicesScope.of(context).signOut(account));
    }
  }

  Future<bool> _isAllowed(Account account) async =>
      account.pin == null ||
      await enterPin(
            context,
            title: t('pin_for', {'name': account.userName}),
            accepts: (typed) => typed == account.pin,
          ) !=
          null;

  List<RowAction> _actionsFor(Account account) => [
    RowAction(
      label: t(account.pin == null ? 'pin_set' : 'pin_change'),
      icon: AppIcons.lock,
      onSelect: () => unawaited(_setPin(account)),
    ),
    if (account.pin != null)
      RowAction(
        label: t('pin_clear'),
        icon: _hasMenus ? AppIcons.lockOpen : null,
        onSelect: () => unawaited(_clearPin(account)),
      ),
    RowAction(label: t('remove_person'), icon: AppIcons.signOut, onSelect: () => unawaited(_remove(account))),
  ];

  Future<void> _openMenu(Account account) async {
    final choice = await showOptions(
      context,
      title: account.userName,
      options: [
        for (final action in _actionsFor(account))
          Option(value: action.onSelect, label: action.label, icon: action.icon),
      ],
    );
    if (choice != null && mounted) {
      _goToMore(isOnMore: false);
      choice.value();
    }
  }

  void _goToMore({required bool isOnMore}) {
    if (isOnMore != _isOnMore) {
      setState(() => _isOnMore = isOnMore);
    }
  }

  void _point(PointerHoverEvent event, {required bool isOnMore}) {
    if (event.delta != Offset.zero) {
      _goToMore(isOnMore: isOnMore);
    }
  }

  void _highlight(int index) => setState(() {
    _isOnMore = _isOnMore && index == _index;
    _index = index;
  });

  void _select(Account? account) {
    if (account == null) {
      return addPerson(context);
    }

    unawaited(_isOnMore ? _openMenu(account) : switchTo(context, account));
  }

  void _hold(Account? account) {
    if (account != null) {
      unawaited(_openMenu(account));
    }
  }

  /// Stops at each person and at their button, and at last where someone is added.
  bool _onTab(TabPress press) {
    final stop = 2 * _index + (_isOnMore ? 1 : 0);
    final next = press.from(stop, count: 2 * _accounts.all.value.length + 1);
    if (next == null) {
      return false;
    }

    setState(() {
      _index = next ~/ 2;
      _isOnMore = next.isOdd;
      _tabs++;
    });
    return true;
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down when _people.hasFocus && _index < _accounts.all.value.length:
        _hasMenus ? _goToMore(isOnMore: true) : _actions.requestFocus();
      case RemoteKey.up when _isOnMore:
        _goToMore(isOnMore: false);
      case RemoteKey.up when _actions.hasFocus:
        _people.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => Observe(
    _accounts.all,
    builder: (context, accounts) {
      final index = _index.clamp(0, accounts.length);
      final person = accounts.elementAtOrNull(index);
      final faceSize = _PersonCard.sizeIn(Room.of(context));
      return ColoredBox(
        color: Palette.background,
        child: RemoteArea(
          canFocus: false,
          onPress: _onPress,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(t('people_title'), style: TextStyles.display),
              const Flexible(child: SizedBox(height: 54)),
              CardRow(
                count: accounts.length + 1,
                extent: faceSize + _PersonCard.gap,
                height: faceSize + _PersonCard.wordsHeight + (_hasMenus ? _MoreButton.height : 0),
                initialIndex: index,
                restartOn: _tabs,
                isCentred: true,
                isAutofocused: true,
                focusNode: _people,
                onHighlight: _highlight,
                onTab: _onTab,
                onSelect: (index) => _select(accounts.elementAtOrNull(index)),
                onHold: _hasMenus ? (index) => _hold(accounts.elementAtOrNull(index)) : null,
                builder: (context, index, {required isFocused}) => _card(accounts, index, isFocused: isFocused),
              ),
              if (!_hasMenus) ...[
                const SizedBox(height: 40),
                SizedBox(
                  height: 48,
                  child: person == null ? null : ButtonRow(focusNode: _actions, actions: _actionsFor(person)),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _card(List<Account> accounts, int index, {required bool isFocused}) {
    final account = accounts.elementAtOrNull(index);
    final card = _PersonCard(
      account: account,
      hasServer: accounts.map((account) => account.serverId).toSet().length > 1,
      isFocused: isFocused && !_isOnMore,
    );
    if (!_hasMenus) {
      return card;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Listener(
          onPointerHover: (event) => _point(event, isOnMore: false),
          // The keys may have gone to the button since the mouse was moved.
          onPointerDown: (_) => _goToMore(isOnMore: false),
          child: card,
        ),
        if (isFocused && account != null)
          MouseRegion(
            onHover: (event) => _point(event, isOnMore: true),
            child: _MoreButton(isFocused: _isOnMore, onPress: () => unawaited(_openMenu(account))),
          ),
      ],
    );
  }
}

/// Opens the menu of a person.
class _MoreButton extends StatelessWidget {
  const _MoreButton({required this.isFocused, required this.onPress});

  static const _size = 36.0;
  static const _gap = 12.0;
  static const height = _gap + _size;

  final bool isFocused;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: _gap),
    child: Semantics(
      button: true,
      label: t('more'),
      child: Pressable(
        onPress: onPress,
        child: Container(
          width: _size,
          height: _size,
          decoration: BoxDecoration(color: isFocused ? Palette.focus : Palette.surfaceRaised, shape: BoxShape.circle),
          child: Icon(AppIcons.more, size: 22, color: isFocused ? Palette.onFocus : Palette.text),
        ),
      ),
    ),
  );
}

/// Without an account, the card for adding someone.
class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.account, required this.hasServer, required this.isFocused});

  static const gap = 44.0;
  static const wordsHeight = 80.0;

  final Account? account;
  final bool hasServer;
  final bool isFocused;

  static double sizeIn(Room room) => room.isLow ? 120 : 150;

  @override
  Widget build(BuildContext context) {
    final size = sizeIn(Room.of(context));
    final account = this.account;
    final detail = (account?.isSignedOut ?? false) ? t('signed_out') : (hasServer ? account?.serverName : null);
    return Semantics(
      button: true,
      child: SizedBox(
        width: size,
        child: Column(
          children: [
            FocusFrame(
              isFocused: isFocused,
              radius: size / 2,
              child: account == null ? _AddCircle(size: size) : Avatar(account: account, size: size),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 6,
              children: [
                if (account?.pin != null) const Icon(AppIcons.lock, size: 17, color: Palette.textMuted),
                Flexible(
                  child: Text(
                    account?.userName ?? t('add_person'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyles.heading.copyWith(
                      color: isFocused || Hands.areFingers(context) ? Palette.text : Palette.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            if (detail != null) Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.small),
          ],
        ),
      ),
    );
  }
}

class _AddCircle extends StatelessWidget {
  const _AddCircle({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: const BoxDecoration(color: Palette.surfaceRaised, shape: BoxShape.circle),
    child: const Icon(AppIcons.add, size: 60, color: Palette.textMuted),
  );
}
