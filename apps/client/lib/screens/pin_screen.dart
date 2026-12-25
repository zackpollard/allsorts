import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/digit_input.dart';
import '../components/digit_page.dart';
import '../components/edges.dart';
import '../components/option_menu.dart';
import '../components/room.dart';
import '../components/sheet.dart';
import '../components/step_page.dart';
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
          // All keys are in sight, or as many of them as there can be.
          builder: (context) => LayoutBuilder(
            builder: (context, room) => SingleChildScrollView(
              child: InMiddle(
                child: _PinInput(
                  title: title,
                  accepts: isRight,
                  keysHeight: room.maxHeight - WithinEdges.lowerOf(context) - _PinInput.aroundKeysIn(Room.of(context)),
                ),
              ),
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

/// Has [account] do without a PIN, once it is clear that it is them. Returns whether they do now.
Future<bool> clearPin(BuildContext context, Account account) async {
  final accounts = ServicesScope.of(context).accounts;
  if (!await checkPin(context, account)) {
    return false;
  }

  await accounts.update(account, (known) => known.copyWith(pin: () => null, isPinAlwaysAsked: false));
  return true;
}

/// Whether [account] is asked for their PIN each time. Only they can end that, or whoever has their phone for a moment
/// could.
Future<void> askPinAlways(BuildContext context, Account account, {required bool isAlways}) async {
  final accounts = ServicesScope.of(context).accounts;
  if (isAlways || await checkPin(context, account)) {
    await accounts.update(account, (known) => known.copyWith(isPinAlwaysAsked: isAlways));
  }
}

class PinScreen extends StatelessWidget {
  const PinScreen({super.key, required this.title, required this.accepts});

  final String title;
  final bool Function(String pin) accepts;

  @override
  Widget build(BuildContext context) => StepPage.suits(context)
      ? DigitPage(
          title: title,
          digitsHeight: _PinInput.digitsHeight,
          builder: (above, keysHeight) =>
              _PinInput(title: title, accepts: accepts, above: above, keysHeight: keysHeight),
        )
      : ColoredBox(
          color: Palette.background,
          child: WholeColumn(
            child: _PinInput(
              title: title,
              accepts: accepts,
              above: [
                Text(title, style: TextStyles.title),
                const SizedBox(height: 30),
              ],
            ),
          ),
        );
}

class _PinInput extends StatefulWidget {
  const _PinInput({required this.title, required this.accepts, this.above = const [], this.keysHeight});

  final String title;
  final bool Function(String pin) accepts;

  /// See [DigitInput.above].
  final List<Widget> above;

  /// See [DigitInput.keysHeight].
  final double? keysHeight;

  /// What an [InMiddle] keeps free, and where the keys are below them the digits with their message as well.
  static double aroundKeysIn(Room room) => 48 + (room.isLow ? 0 : digitsHeight);

  static const _messageHeight = 64.0;

  /// See [DigitPage.digitsHeight].
  static const digitsHeight = _Dot.size + _messageHeight;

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
    messageHeight: Room.of(context).isLow ? 36 : _PinInput._messageHeight,
    above: widget.above,
    keysHeight: widget.keysHeight,
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.isFilled, required this.isNext});

  static const size = 22.0;

  final bool isFilled;
  final bool isNext;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: isFilled ? Palette.accent : Palette.clear,
      border: Border.all(color: isFilled || isNext ? Palette.accent : Palette.textMuted, width: 2),
    ),
  );
}
