import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/dialog.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/tv_keyboard.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';

/// Signs in another device by the code it shows, so that nobody has to type a password there.
class ApproveDeviceScreen extends StatefulWidget {
  const ApproveDeviceScreen({super.key});

  @override
  State<ApproveDeviceScreen> createState() => _ApproveDeviceScreenState();
}

class _ApproveDeviceScreenState extends State<ApproveDeviceScreen> {
  late final Session _session = SessionScope.of(context);
  final _keyboard = FocusNode();
  final _who = FocusNode();
  String _code = '';
  String _message = '';

  /// Null for the person signed in here.
  UserDto? _person;

  String get _name => _person?.name ?? _session.account.userName;

  @override
  void dispose() {
    _keyboard.dispose();
    _who.dispose();
    super.dispose();
  }

  void _type(String text) {
    if (_code.length == quickConnectLength || int.tryParse(text) == null) {
      return;
    }

    setState(() {
      _code += text;
      _message = '';
    });
    if (_code.length == quickConnectLength) {
      unawaited(_approve());
    }
  }

  Future<void> _approve() async {
    try {
      final answer = await holdWhile(context, _session.own.approveDevice(_code, userId: _person?.id));
      if (!mounted) {
        return;
      }

      if (answer == CodeAnswer.approved) {
        await tell(context, title: t('approved'), detail: t('approved_detail', {'name': _name}));
        if (mounted) {
          Navigator.of(context).pop();
        }
        return;
      }

      _reject(t('approve_unknown'));
    } on Exception catch (error, stack) {
      if (mounted) {
        ServicesScope.of(context).logger.error('Could not approve the device', error, stack);
        _reject(describeError(error));
      }
    }
  }

  void _reject(String message) => setState(() {
    _code = '';
    _message = message;
  });

  Future<void> _choosePerson() async {
    try {
      final people = await holdWhile(context, _session.own.getPeople());
      if (!mounted) {
        return;
      }

      final choice = await showOptions<String?>(
        context,
        title: t('approve_for'),
        selected: _person?.id ?? _session.account.userId,
        options: [
          for (final person in people) Option(value: person.id, label: person.name ?? '', icon: AppIcons.person),
        ],
      );
      if (choice != null && mounted) {
        setState(() => _person = people.firstWhere((person) => person.id == choice.value));
      }
    } on Exception catch (error, stack) {
      if (mounted) {
        ServicesScope.of(context).logger.error('Could not list the people', error, stack);
        await tell(context, title: describeError(error));
      }
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down when _keyboard.hasFocus && _session.profile.isAdministrator:
        _who.requestFocus();
      case RemoteKey.up when _who.hasFocus:
        _keyboard.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(t('approve_device'), style: TextStyles.title),
            const SizedBox(height: 10),
            SizedBox(
              width: 760,
              child: Text(
                t('approve_help'),
                style: TextStyles.body.copyWith(color: Palette.textMuted),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 26),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [for (var i = 0; i < quickConnectLength; i++) _Digit(_code.characters.elementAtOrNull(i))],
              ),
            ),
            SizedBox(
              height: 54,
              child: Center(
                child: Text(_message, style: TextStyles.body.copyWith(color: Palette.accent)),
              ),
            ),
            SizedBox(
              width: 340,
              child: TvKeyboard(
                layout: KeyboardLayout.digits,
                focusNode: _keyboard,
                onType: _type,
                onErase: () => setState(() => _code = _code.characters.skipLast(1).string),
              ),
            ),
            if (_session.profile.isAdministrator) ...[
              const SizedBox(height: 26),
              ButtonRow(
                focusNode: _who,
                actions: [
                  RowAction(
                    label: t('approve_as', {'name': _name}),
                    icon: AppIcons.person,
                    onSelect: () => unawaited(_choosePerson()),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _Digit extends StatelessWidget {
  const _Digit(this.digit);

  final String? digit;

  @override
  Widget build(BuildContext context) => Container(
    width: 54,
    height: 64,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Palette.surface,
      borderRadius: BorderRadius.circular(Sizes.radius),
      border: Border.all(color: digit == null ? Palette.surfaceRaised : Palette.accent, width: 2),
    ),
    child: Text(digit ?? '', style: TextStyles.title),
  );
}
