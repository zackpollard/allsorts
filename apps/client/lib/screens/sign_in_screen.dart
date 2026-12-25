import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/avatar.dart';
import '../components/button_row.dart';
import '../components/dialog.dart';
import '../components/load_view.dart';
import '../components/markable.dart';
import '../components/option_menu.dart';
import '../components/qr_view.dart';
import '../components/room.dart';
import '../components/spinner.dart';
import '../components/stay_awake.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'form_screen.dart';
import 'text_entry_screen.dart';

/// Quick Connect first, because typing a password with a remote is miserable.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.server, this.person});

  final ServerInfo server;

  /// Who has been here before, and comes first now.
  final Account? person;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  static const _helpWidth = 540.0;

  /// Where there is less room for the picture of the code, the button for the browser is of more use.
  static const _leastPicture = 150.0;

  late final Services _services = ServicesScope.of(context);
  late final _route = OneAddress(widget.server.baseUrl);
  late final SignIn _signIn = SignIn(
    server: widget.server,
    client: _services.createClient(_route),
    accounts: _services.accounts,
  );

  /// Null where people have no browser at hand.
  late final OtherApps? _browser = _services.platform.isNear ? _services.platform.otherApps : null;
  final _browserButton = FocusNode();
  final _list = FocusNode();
  late List<UserDto> _people = [?_returning];
  String? _code;
  bool _hasCode = true;
  bool _isBusy = false;
  String? _message;
  String _notice = '';
  String _typedName = '';

  UserDto? get _returning => switch (widget.person) {
    final Account person => UserDto.of(id: person.userId, name: person.userName, primaryImageTag: person.imageTag),
    null => null,
  };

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
    // Nothing of a server that nobody here is on stays on the device, not even who is on it.
    if (_services.accounts.addressesOf(widget.server.id) == null) {
      unawaited(_services.pictures.removeServer(widget.server.id));
    }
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
        await _signIn.quickConnect(onCode: (code) => setState(() => _code = code)).run();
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

  Future<void> _openBrowser(Uri page) async {
    if (!await _browser!.open(page) && mounted) {
      await tell(context, title: t('sign_in_no_browser'), detail: '$page');
    }
  }

  /// Servers may keep this list private, so an empty one is normal.
  Future<void> _loadPeople() async {
    try {
      final people = await _signIn.getPublicUsers();
      final id = widget.person?.userId;
      if (mounted) {
        setState(
          () => _people = [
            ?people.where((person) => person.id == id).firstOrNull ?? _returning,
            ...people.where((person) => person.id != id),
          ],
        );
      }
    } on Exception catch (error) {
      _services.logger.debug('No public users: $error');
    }
  }

  Future<void> _loadNotice() async {
    try {
      final notice = await _signIn.getMessage();
      if (mounted) {
        setState(() => _notice = notice);
      }
    } on Exception catch (error) {
      _services.logger.debug('No message from the server: $error');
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
          _message = _describe(error, name.trim());
        });
      }
    }
  }

  String _describe(Exception error, String name) => switch (error) {
    RequestRejected(isUnauthorized: true) when _services.platform.hasTextInput => t('sign_in_error_check', {
      'server': widget.server.name,
      'name': name,
    }),
    RequestRejected(isUnauthorized: true) => t('sign_in_error_password'),
    RequestRejected(statusCode: 403) => t('sign_in_error_refused'),
    _ => describeError(error),
  };

  Future<void> _resetPassword() async {
    final name = await enterText(context, title: t('username'), initial: widget.person?.userName ?? '');
    if (name == null || name.isEmpty || !mounted) {
      return;
    }

    try {
      final start = await holdWhile(context, _signIn.forgotPassword(name));
      if (!mounted) {
        return;
      }

      return switch (start.action) {
        ForgotPasswordAction.pinCode => await _enterResetPin(name, file: start.pinFile ?? ''),
        ForgotPasswordAction.inNetworkRequired => await tell(context, title: t('reset_at_home')),
        _ => await tell(context, title: t('reset_ask'), detail: t('reset_ask_detail')),
      };
    } on Exception catch (error, stack) {
      _services.logger.error('Could not reset the password', error, stack);
      if (mounted) {
        setState(() => _message = describeError(error));
      }
    }
  }

  Future<void> _enterResetPin(String name, {required String file}) async {
    var detail = t('reset_pin_detail', {'file': file});
    while (mounted) {
      final typed = await enterText(context, title: t('reset_pin'), detail: detail);
      if (typed == null || !mounted) {
        return;
      }

      final password = await holdWhile(context, _signIn.redeemPin(typed));
      if (!mounted) {
        return;
      }

      if (password != null) {
        await tell(context, title: t('reset_done', {'password': password}), detail: t('reset_done_detail'));
        return mounted ? _submit(name, password) : null;
      }

      detail = t('reset_pin_wrong', {'file': file});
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

  Uri _pageFor(String code) => Uri.parse('${widget.server.baseUrl}/web/#/quickconnect?code=$code');

  Widget _codePanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(t('sign_in_code_title'), style: TextStyles.heading),
      _gap,
      if (_code case final String code) ...[
        Text(_group(code), style: TextStyles.code.copyWith(color: Palette.accent)),
        _gap,
        if (_browser != null) ...[
          ButtonRow(
            focusNode: _browserButton,
            isOpenEnded: true,
            actions: [
              RowAction(
                label: t('sign_in_browser'),
                icon: AppIcons.world,
                onSelect: () => unawaited(_openBrowser(_pageFor(code))),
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
                    child: SizedBox(width: _helpWidth, child: _help(code)),
                  ),
          ),
        ),
      ] else
        const Spinner(),
    ],
  );

  Widget _help(String code) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 28,
    children: [
      QrView('${_pageFor(code)}', size: 230),
      Expanded(
        child: Text(t('sign_in_code_help'), style: TextStyles.body.copyWith(color: Palette.textMuted)),
      ),
    ],
  );

  Widget get _gap => SizedBox(height: _isTight ? 12 : 26);

  /// `123456` as `123 456`, which is easier to carry over to a phone.
  static String _group(String code) => code.replaceAllMapped(RegExp('...(?=.)'), (part) => '${part[0]} ');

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
                picture: Avatar(account: _signIn.accountOf(person), size: Avatar.inList, route: _route),
              ),
            Option(value: () => _signInAs(null), label: t('another_person'), icon: AppIcons.add),
            Option(value: _resetPassword, label: t('password_forgotten'), icon: AppIcons.password),
          ],
        ),
      ),
    ],
  );
}
