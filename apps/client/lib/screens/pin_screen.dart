import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/digit_input.dart';
import '../components/room.dart';
import '../constants.dart';
import '../i18n.dart';
import '../theme.dart';

/// Asks for a PIN until [accepts] agrees. Returns null when left with Back.
Future<String?> enterPin(BuildContext context, {required String title, bool Function(String pin)? accepts}) =>
    Navigator.of(context).push(screenRoute(PinScreen(title: title, accepts: accepts ?? (_) => true), hasPerson: false));

class PinScreen extends StatefulWidget {
  const PinScreen({super.key, required this.title, required this.accepts});

  final String title;
  final bool Function(String pin) accepts;

  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen> {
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
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: WholeColumn(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.title, style: TextStyles.title),
          const SizedBox(height: 30),
          DigitInput(
            controller: _pin,
            length: pinLength,
            label: widget.title,
            isSecret: true,
            onChanged: _onChanged,
            cell: (digit, {required isNext}) => _Dot(isFilled: digit != null, isNext: isNext),
            spacing: 22,
            message: _isWrong ? t('pin_wrong') : '',
            messageHeight: 64,
          ),
        ],
      ),
    ),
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
