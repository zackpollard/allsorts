import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../theme.dart';
import 'observe.dart';
import 'pressable.dart';

/// Digits to click, for someone at a desk with only the mouse in their hand. What is typed on the keyboard does not show
/// here. A digit looks like the others again as soon as it was clicked, so that a PIN cannot be read from where the
/// pointer rests.
class DigitPad extends StatelessWidget {
  const DigitPad({super.key, required this.onType, required this.onErase});

  static const _gap = 8.0;
  static const _rows = ['123', '456', '789'];

  final ValueChanged<String> onType;
  final VoidCallback onErase;

  @override
  Widget build(BuildContext context) => Directionality(
    // As on every phone, whatever way the language is read.
    textDirection: TextDirection.ltr,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: _gap,
      children: [
        for (final row in _rows) _line([for (final digit in row.split('')) _digit(digit)]),
        _line([
          const SizedBox(width: _PadKey.width),
          _digit('0'),
          _PadKey(label: t('delete'), icon: AppIcons.erase, onPress: onErase),
        ]),
      ],
    ),
  );

  static Widget _line(List<Widget> keys) => Row(mainAxisSize: MainAxisSize.min, spacing: _gap, children: keys);

  Widget _digit(String digit) => _PadKey(label: digit, onPress: () => onType(digit));
}

class _PadKey extends StatefulWidget {
  const _PadKey({required this.label, this.icon, required this.onPress});

  static const width = 84.0;
  static const _height = 48.0;

  final String label;

  /// Shown instead of the label.
  final IconData? icon;
  final VoidCallback onPress;

  @override
  State<_PadKey> createState() => _PadKeyState();
}

class _PadKeyState extends State<_PadKey> {
  bool _isPointed = false;

  void _point({required bool isPointed}) => setState(() => _isPointed = isPointed);

  /// Lights it only when the mouse comes from elsewhere. A page that opens after a PIN has the last digit of that under
  /// the mouse.
  void _hover(PointerHoverEvent event) {
    final before = event.localPosition - event.localDelta;
    if (!context.size!.contains(before)) {
      _point(isPointed: true);
    }
  }

  void _press() {
    _point(isPointed: false);
    widget.onPress();
  }

  @override
  Widget build(BuildContext context) =>
      Observe(Hands.of(context)!.inUse, builder: (_, hand) => _build(isLit: _isPointed && hand == Hand.mouse));

  Widget _build({required bool isLit}) {
    final color = isLit ? Palette.onFocus : Palette.text;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onPress,
      child: MouseRegion(
        onHover: _hover,
        onExit: (_) => _point(isPointed: false),
        child: Pressable(
          onPress: _press,
          isTyping: true,
          child: Container(
            width: _PadKey.width,
            height: _PadKey._height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isLit ? Palette.focus : Palette.surfaceRaised,
              borderRadius: BorderRadius.circular(Sizes.radius),
            ),
            child: switch (widget.icon) {
              final IconData icon => Icon(icon, size: 22, color: color),
              null => Text(widget.label, style: TextStyles.heading.copyWith(color: color)),
            },
          ),
        ),
      ),
    );
  }
}
