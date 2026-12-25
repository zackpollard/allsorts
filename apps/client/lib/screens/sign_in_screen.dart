import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/load_view.dart';
import '../components/markable.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/room.dart';
import '../components/spinner.dart';
import '../components/stay_awake.dart';
import '../components/step_page.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'device_request_view.dart';
import 'form_screen.dart';
import 'server_door.dart';
import 'sign_in_by_hand.dart';
import 'open_page.dart';
import 'text_entry_screen.dart';

class SignInScreen extends StatelessWidget {
  const SignInScreen({super.key, required this.server, this.person, this.known, this.onOtherServer});

  final ServerInfo server;

  /// Who has been here before, and comes first now.
  final Account? person;

  /// See [SignInByHand.known].
  final Account? known;

  /// See [SignInByHand.onOtherServer].
  final VoidCallback? onOtherServer;

  @override
  Widget build(BuildContext context) => StepPage.suits(context)
      ? SignInByHand(server: server, person: person, known: known, onOtherServer: onOtherServer)
      : _SignInFromAfar(server: server, person: person);
}

/// Quick Connect first, because typing a password with a remote is miserable.
class _SignInFromAfar extends StatefulWidget {
  const _SignInFromAfar({required this.server, required this.person});

  final ServerInfo server;
  final Account? person;

  @override
  State<_SignInFromAfar> createState() => _SignInFromAfarState();
}

class _SignInFromAfarState extends State<_SignInFromAfar> {
  /// What the column has on a TV. In a smaller window what is in it shrinks.
  static const _codeWidth = 540.0;

  /// Where there is less room for the picture of the code, the button for the browser is of more use.
  static const _leastPicture = 150.0;

  late final Services _services = ServicesScope.of(context);
  late final _door = ServerDoor(_services, widget.server, person: widget.person);
  late final SignIn _signIn = _door.newSignIn();
  late final QuickConnect _quickConnect = waitForGuests(_services, _signIn);

  /// Null where people have no browser at hand.
  late final OtherApps? _browser = _services.platform.isNear ? _services.platform.otherApps : null;
  final _browserButton = FocusNode();
  final _list = FocusNode();
  late List<UserDto> _people = [?_door.returning];
  bool _hasCode = true;
  bool _isBusy = false;
  String? _message;
  String _notice = '';
  String _typedName = '';

  @override
  void initState() {
    super.initState();
    unawaited(_startQuickConnect());
    unawaited(_loadPeople());
    unawaited(_loadNotice());
  }

  @override
  void dispose() {
    _signIn.cancel();
    _browserButton.dispose();
    _list.dispose();
    _door.close();
    super.dispose();
  }

  Future<void> _startQuickConnect() async {
    try {
      final isEnabled = await _signIn.isQuickConnectEnabled();
      if (!mounted) {
        return;
      }

      setState(() => _hasCode = isEnabled);
      if (isEnabled) {
        await _quickConnect.run();
      }
    } on Exception catch (error, stack) {
      _services.logger.error('Quick Connect failed', error, stack);
      if (mounted) {
        if (_browserButton.hasFocus) {
          _list.requestFocus();
        }
        setState(() => _hasCode = false);
      }
    }
  }

  Future<void> _loadPeople() async {
    final people = await _door.getPeople();
    if (people != null && mounted) {
      setState(() => _people = people);
    }
  }

  Future<void> _loadNotice() async {
    final notice = await _door.getNotice();
    if (mounted) {
      setState(() => _notice = notice);
    }
  }

  Future<void> _signInAs(UserDto? person) async {
    if (_isBusy) {
      return;
    }

    final needsPassword = person?.hasPassword ?? true;
    if (needsPassword && _services.platform.hasTextInput) {
      return _signInAtDesk(person?.name);
    }

    final name = person?.name ?? await enterText(context, title: t('username'));
    if (name == null || name.isEmpty || !mounted) {
      return;
    }

    final password = needsPassword
        ? await enterText(context, title: t('password', {'name': name}), detail: t('password_none'), isSecret: true)
        : '';
    if (password != null && mounted) {
      await _submit(name, password);
    }
  }

  /// With no [name] asks for both at once, as people with a keyboard and password managers expect it. Asks again until
  /// it works, because another try takes a second there. What was typed or filled in stays, to be looked at.
  Future<void> _signInAtDesk(String? name) async {
    setState(() => _message = null);
    var password = '';
    do {
      final typed = await fillIn(
        context,
        title: name == null ? t('sign_in_title', {'server': widget.server.name}) : t('password', {'name': name}),
        detail: _message ?? '',
        lines: [
          if (name == null)
            FormLine(label: t('username'), initial: _typedName, autofillHints: const [AutofillHints.username]),
          FormLine(
            label: t('password_label'),
            initial: password,
            hint: t('password_none'),
            isSecret: true,
            autofillHints: const [AutofillHints.password],
          ),
        ],
      );
      final username = name ?? typed?.first ?? '';
      if (typed == null || username.isEmpty || !mounted) {
        return;
      }

      if (name == null) {
        _typedName = username;
      }
      password = typed.last;
      await _submit(username, password);
    } while (mounted && _message != null);
  }

  Future<void> _submit(String name, String password) async {
    setState(() {
      _isBusy = true;
      _message = null;
    });
    try {
      await _signIn.withPassword(username: name, password: password);
      if (mounted) {
        // Someone with a PIN still has to enter it, on the first screen.
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _message = _door.describeRefusal(error, name: _services.platform.hasTextInput ? name.trim() : null);
        });
      }
    }
  }

  Future<void> _resetPassword() async {
    final name = await enterText(context, title: t('username'), initial: widget.person?.userName ?? '');
    if (name == null || name.isEmpty || !mounted) {
      return;
    }

    try {
      final password = await resetPassword(context, _signIn, name);
      if (password != null && mounted) {
        await _submit(name, password);
      }
    } on Exception catch (error, stack) {
      _services.logger.error('Could not reset the password', error, stack);
      if (mounted) {
        setState(() => _message = describeError(error));
      }
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when _list.hasFocus && _browserButton.context != null:
        _browserButton.requestFocus();
      case RemoteKey.right when _browserButton.hasFocus:
        _list.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Padding(
      padding: _isTight
          ? Room.marginsOf(context, bottom: 16).copyWith(top: Room.of(context).titleTop)
          : const EdgeInsets.fromLTRB(110, 90, 110, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t('sign_in_title', {'server': widget.server.name}), style: TextStyles.display),
          SizedBox(height: _isTight ? 16 : 44),
          Expanded(
            child: RemoteArea(
              canFocus: false,
              onPress: _onPress,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_hasCode) ...[
                    Expanded(
                      flex: 6,
                      child: StayAwake(limit: readingLimit, child: _codePanel()),
                    ),
                    SizedBox(width: _isTight ? 32 : 70),
                  ],
                  // Keeps its focus when the code beside it goes away.
                  Expanded(key: const ValueKey('people'), flex: 5, child: _peoplePanel()),
                  if (!_hasCode) const Spacer(flex: 4),
                ],
              ),
            ),
          ),
          if (_notice.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Markable(
                child: Text(_notice, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyles.small),
              ),
            ),
        ],
      ),
    ),
  );

  bool get _isTight => !Room.of(context).isAmple;

  Widget _codePanel() => ObserveAll([
    _quickConnect.code,
    _quickConnect.arrived,
  ], builder: (context) => _quickConnect.arrived.value.isEmpty ? _buildCode() : _buildArrivals());

  /// Smaller where there is no room for everybody, so that nobody is out of sight, nor the button.
  Widget _buildArrivals() => FittedBox(
    alignment: AlignmentDirectional.topStart,
    fit: BoxFit.scaleDown,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _codeWidth),
      child: Arrivals(people: _quickConnect.arrived.value, server: widget.server, onGoOn: _quickConnect.goOn),
    ),
  );

  Widget _buildCode() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(t('sign_in_code_title'), style: TextStyles.heading),
      _gap,
      if (_quickConnect.code.value case final String code) ...[
        Text(groupCode(code), style: TextStyles.code.copyWith(color: Palette.accent)),
        _gap,
        if (_browser != null) ...[
          ButtonRow(
            focusNode: _browserButton,
            isOpenEnded: true,
            actions: [
              RowAction(
                label: t('sign_in_browser'),
                icon: AppIcons.world,
                onSelect: () => unawaited(openPage(context, widget.server.getCodePage(code))),
              ),
            ],
          ),
          _gap,
        ],
        // The number is what everybody needs. In the largest size this makes way for it.
        Flexible(
          child: LayoutBuilder(
            builder: (context, room) => _browser != null && room.maxHeight < _leastPicture
                ? const SizedBox.shrink()
                : FittedBox(
                    alignment: AlignmentDirectional.topStart,
                    fit: BoxFit.scaleDown,
                    child: SizedBox(width: _codeWidth, child: _help()),
                  ),
          ),
        ),
      ] else
        const Spinner(),
    ],
  );

  Widget _help() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 28,
    children: [
      RequestPicture(server: widget.server, quickConnect: _quickConnect, size: 230),
      Expanded(
        child: Text(
          t('sign_in_code_help', {'app': appName, 'action': t('sign_in_tv')}),
          style: TextStyles.body.copyWith(color: Palette.textMuted),
        ),
      ),
    ],
  );

  Widget get _gap => SizedBox(height: _isTight ? 12 : 26);

  Widget _peoplePanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        spacing: 14,
        children: [
          Flexible(
            child: Text(t(_hasCode ? 'sign_in_choose_person' : 'sign_in_with_password'), style: TextStyles.heading),
          ),
          if (_isBusy) const Spinner(size: 22),
        ],
      ),
      const SizedBox(height: 16),
      if (_message case final String message)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Markable(
            child: Text(message, style: TextStyles.body.copyWith(color: Palette.accent)),
          ),
        ),
      Expanded(
        child: OptionList<Future<void> Function()>(
          focusNode: _list,
          isAutofocused: true,
          onSelect: (option) => unawaited(option.value()),
          options: [
            for (final person in _people)
              Option(
                value: () => _signInAs(person),
                label: person.name ?? '',
                picture: _door.faceOf(person, size: Avatar.inList),
              ),
            Option(value: () => _signInAs(null), label: t('another_person'), icon: AppIcons.add),
            Option(value: _resetPassword, label: t('password_forgotten'), icon: AppIcons.password),
          ],
        ),
      ),
    ],
  );
}
