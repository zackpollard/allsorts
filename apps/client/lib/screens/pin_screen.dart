import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/digit_input.dart';
import '../components/option_menu.dart';
import '../components/room.dart';
import '../components/sheet.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';

/// Asks for a PIN until [accepts] agrees. Returns null when left with Back. In a menu it takes the place of that, with the
/// way back to it, and else it has a page.
Future<String?> enterPin(BuildContext context, {required String title, bool Function(String pin)? accepts}) {
  bool isRight(String pin) => accepts?.call(pin) ?? true;
  return ModalRoute.of(context) is OverRoute
      ? showPanel(
          context,
          title: title,
          builder: (_) => SingleChildScrollView(
            child: InMiddle(
              child: _PinInput(title: title, accepts: isRight),
            ),
          ),
        )
      : Navigator.of(context).push(screenRoute(PinScreen(title: title, accepts: isRight), hasPerson: false));
}

/// Whether it is [account] who wants something: asks for their PIN, if they have one.
Future<bool> checkPin(BuildContext context, Account account) async {
  final pin = account.pin;
  final title = t('pin_for', {'name': account.userName});
  return pin == null || await enterPin(context, title: title, accepts: (typed) => typed == pin) != null;
}

/// Has [account] choose a PIN, once it is clear that it is them. Leaves everything as it is when they go back.
Future<void> choosePin(BuildContext context, Account account) async {
  if (!await checkPin(context, account) || !context.mounted) {
    return;
  }

  final pin = await enterPin(context, title: t('pin_choose', {'name': account.userName}));
  if (pin == null || !context.mounted) {
    return;
  }

  final repeated = await enterPin(context, title: t('pin_repeat'), accepts: (typed) => typed == pin);
  if (repeated != null && context.mounted) {
    await ServicesScope.of(context).accounts.update(account, (known) => known.copyWith(pin: () => pin));
  }
}

class PinScreen extends StatelessWidget {
  const PinScreen({super.key, required this.title, required this.accepts});

  final String title;
  final bool Function(String pin) accepts;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: WholeColumn(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: TextStyles.title),
          const SizedBox(height: 30),
          _PinInput(title: title, accepts: accepts),
        ],
      ),
    ),
  );
}

class _PinInput extends StatefulWidget {
  const _PinInput({required this.title, required this.accepts});

  final String title;
  final bool Function(String pin) accepts;

  @override
  State<_PinInput> createState() => _PinInputState();
}

class _PinInputState extends State<_PinInput> {
  final _pin = TextEditingController();
  bool _isWrong = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  void _onChanged(String pin) {
    final isComplete = pin.length == pinLength;
    if (isComplete && widget.accepts(pin)) {
      return Navigator.of(context).pop(pin);
    }

    if (isComplete) {
      _pin.clear();
    }
    setState(() => _isWrong = isComplete);
  }

  @override
  Widget build(BuildContext context) => DigitInput(
    controller: _pin,
    length: pinLength,
    label: widget.title,
    isSecret: true,
    onChanged: _onChanged,
    cell: (digit, {required isNext}) => _Dot(isFilled: digit != null, isNext: isNext),
    spacing: 22,
    message: _isWrong ? t('pin_wrong') : '',
    // All of the pad is in sight on a phone that lies on its side.
    messageHeight: Room.of(context).isLow ? 36 : 64,
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.isFilled, required this.isNext});

  final bool isFilled;
  final bool isNext;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: isFilled ? Palette.accent : Palette.clear,
      border: Border.all(color: isFilled || isNext ? Palette.accent : Palette.textMuted, width: 2),
    ),
  );
}
