import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../theme.dart';
import 'observe.dart';
import 'pressable.dart';

/// Digits to click or tap, for someone with no keyboard in their hand. What is typed on one does not show here. A digit
/// looks like the others again as soon as it was clicked, so that a PIN cannot be read from where the pointer rests.
class DigitPad extends StatelessWidget {
  const DigitPad({
    super.key,
    required this.onType,
    required this.onErase,
    this.onPoint,
    this.keySize = const Size(84, leastKey),
  });

  static const gap = 8.0;

  /// How high a key is at least.
  static const leastKey = 48.0;

  /// How high a key for a thumb is where there is room for it.
  static const bestKey = 60.0;
  static const _rows = ['123', '456', '789'];

  /// All keys below each other at their best, and with nothing to spare.
  static const bestHeight = 4 * bestKey + 3 * gap;
  static const leastHeight = 4 * leastKey + 3 * gap;

  /// Keys that take all of the [room] from side to side, and as much of its height as does them good.
  static Size keyIn(Size room) =>
      Size((room.width - 2 * gap) / 3, ((room.height - 3 * gap) / 4).clamp(leastKey, bestKey));

  final ValueChanged<String> onType;
  final VoidCallback onErase;

  /// For numbers that can have a point in them.
  final VoidCallback? onPoint;
  final Size keySize;

  @override
  Widget build(BuildContext context) => Directionality(
    // As on every phone, whatever way the language is read.
    textDirection: TextDirection.ltr,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: gap,
      children: [
        for (final row in _rows) _line([for (final digit in row.split('')) _digit(digit)]),
        _line([
          if (onPoint case final VoidCallback onPoint)
            _PadKey(label: '.', size: keySize, onPress: onPoint)
          else
            SizedBox(width: keySize.width),
          _digit('0'),
          _PadKey(label: t('delete'), icon: AppIcons.erase, size: keySize, onPress: onErase),
        ]),
      ],
    ),
  );

  static Widget _line(List<Widget> keys) => Row(mainAxisSize: MainAxisSize.min, spacing: gap, children: keys);

  Widget _digit(String digit) => _PadKey(label: digit, size: keySize, onPress: () => onType(digit));
}

class _PadKey extends StatefulWidget {
  const _PadKey({required this.label, this.icon, required this.size, required this.onPress});

  final String label;

  /// Shown instead of the label.
  final IconData? icon;
  final Size size;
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
            width: widget.size.width,
            height: widget.size.height,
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
