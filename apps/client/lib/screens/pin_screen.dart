import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/tv_keyboard.dart';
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
  String _pin = '';
  bool _isWrong = false;

  void _type(String text) {
    if (_pin.length == pinLength || int.tryParse(text) == null) {
      return;
    }

    final pin = _pin + text;
    final isComplete = pin.length == pinLength;
    if (isComplete && widget.accepts(pin)) {
      setState(() => _pin = pin);
      Navigator.of(context).pop(pin);
      return;
    }

    setState(() {
      _pin = isComplete ? '' : pin;
      _isWrong = isComplete;
    });
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.title, style: TextStyles.title),
          const SizedBox(height: 30),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 22,
            children: [for (var i = 0; i < pinLength; i++) _Dot(isFilled: i < _pin.length)],
          ),
          SizedBox(
            height: 64,
            child: Center(
              child: Text(_isWrong ? t('pin_wrong') : '', style: TextStyles.body.copyWith(color: Palette.accent)),
            ),
          ),
          SizedBox(
            width: 340,
            child: TvKeyboard(
              layout: KeyboardLayout.digits,
              onType: _type,
              onErase: () => setState(() => _pin = _pin.characters.skipLast(1).string),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.isFilled});

  final bool isFilled;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: isFilled ? Palette.accent : Palette.clear,
      border: Border.all(color: isFilled ? Palette.accent : Palette.textMuted, width: 2),
    ),
  );
}
