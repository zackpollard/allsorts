import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/load_view.dart';
import '../components/option_menu.dart';
import '../components/spinner.dart';
import '../components/stay_awake.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import 'text_entry_screen.dart';

/// Quick Connect first, because typing a password with a remote is miserable.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.server});

  final ServerInfo server;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final Services _services = ServicesScope.of(context);
  late final SignIn _signIn = SignIn(
    server: widget.server,
    client: _services.createClient(widget.server.baseUrl),
    accounts: _services.accounts,
  );
  List<UserDto> _people = const [];
  String? _code;
  bool _hasCode = true;
  bool _isBusy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_startQuickConnect());
    unawaited(_loadPeople());
  }

  @override
  void dispose() {
    _signIn.cancel();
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
        setState(() => _hasCode = false);
      }
    }
  }

  /// Servers may keep this list private, so an empty one is normal.
  Future<void> _loadPeople() async {
    try {
      final people = await _signIn.getPublicUsers();
      if (mounted) {
        setState(() => _people = people);
      }
    } on Exception catch (error) {
      _services.logger.debug('No public users: $error');
    }
  }

  Future<void> _signInAs(UserDto? person) async {
    if (_isBusy) {
      return;
    }

    final name = person?.name ?? await enterText(context, title: t('username'));
    if (name == null || name.isEmpty || !mounted) {
      return;
    }

    final needsPassword = person?.hasPassword ?? true;
    final password = needsPassword
        ? await enterText(context, title: t('password', {'name': name}), isSecret: true)
        : '';
    if (password == null || !mounted) {
      return;
    }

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
      final isRefused = error is RequestRejected && error.isUnauthorized;
      if (mounted) {
        setState(() {
          _isBusy = false;
          _message = isRefused ? t('sign_in_error_password') : describeError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(110, 90, 110, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t('sign_in_title', {'server': widget.server.name}), style: TextStyles.display),
          const SizedBox(height: 44),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_hasCode) ...[Expanded(flex: 6, child: StayAwake(child: _codePanel())), const SizedBox(width: 70)],
                // Keeps its focus when the code beside it goes away.
                Expanded(key: const ValueKey('people'), flex: 5, child: _peoplePanel()),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _codePanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(t('sign_in_code_title'), style: TextStyles.heading),
      const SizedBox(height: 26),
      SizedBox(
        height: 84,
        child: _code == null ? const Spinner() : Text(_code!, style: TextStyles.code.copyWith(color: Palette.accent)),
      ),
      const SizedBox(height: 26),
      Text(t('sign_in_code_help'), style: TextStyles.body.copyWith(color: Palette.textMuted)),
    ],
  );

  Widget _peoplePanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        spacing: 14,
        children: [
          Text(t('sign_in_choose_person'), style: TextStyles.heading),
          if (_isBusy) const Spinner(size: 22),
        ],
      ),
      const SizedBox(height: 16),
      if (_message case final String message)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(message, style: TextStyles.body.copyWith(color: Palette.accent)),
        ),
      Expanded(
        child: OptionList<UserDto?>(
          isAutofocused: true,
          onSelect: (option) => unawaited(_signInAs(option.value)),
          options: [
            for (final person in _people) Option(value: person, label: person.name ?? '', icon: AppIcons.person),
            Option(value: null, label: t('another_person'), icon: AppIcons.add),
          ],
        ),
      ),
    ],
  );
}
