import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'tv_keyboard.dart';

/// A number of a certain [length], such as a PIN, and what it is typed with. [controller] holds the digits.
class DigitInput extends StatelessWidget {
  const DigitInput({
    super.key,
    required this.controller,
    required this.length,
    required this.onChanged,
    required this.cell,
    this.focusNode,
    this.spacing = 12,
    this.message = '',
    this.messageHeight = 54,
  });

  static const _keyboardWidth = 340.0;

  final TextEditingController controller;
  final int length;

  /// Called for what is typed here, not for what is put into [controller].
  final ValueChanged<String> onChanged;

  /// Shows one of the digits. Null where there is none yet.
  final Widget Function(String? digit) cell;
  final FocusNode? focusNode;
  final double spacing;

  /// Stands below the digits, in a room of its own so that nothing moves when it comes.
  final String message;
  final double messageHeight;

  void _change(String digits) {
    controller.text = digits;
    onChanged(digits);
  }

  void _type(String text) {
    if (controller.text.length < length && int.tryParse(text) != null) {
      _change(controller.text + text);
    }
  }

  void _erase() {
    if (controller.text.isNotEmpty) {
      _change(controller.text.characters.skipLast(1).string);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder(
          valueListenable: controller,
          builder: (context, value, _) => Row(
            mainAxisSize: MainAxisSize.min,
            spacing: spacing,
            children: [for (var i = 0; i < length; i++) cell(value.text.characters.elementAtOrNull(i))],
          ),
        ),
      ),
      SizedBox(
        height: messageHeight,
        child: Center(
          child: Text(message, style: TextStyles.body.copyWith(color: Palette.accent)),
        ),
      ),
      SizedBox(
        width: _keyboardWidth,
        child: TvKeyboard(layout: KeyboardLayout.digits, focusNode: focusNode, onType: _type, onErase: _erase),
      ),
    ],
  );
}
