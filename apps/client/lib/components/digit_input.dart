import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';
import '../theme.dart';
import 'desk_text.dart';
import 'digit_pad.dart';
import 'tv_keyboard.dart';

/// Shows one of the digits, or room for it while there is none yet. At a desk one [isNext].
typedef DigitCell = Widget Function(String? digit, {required bool isNext});

/// A number of a certain [length], such as a PIN, and what it is typed with. [controller] holds the digits. At a desk
/// they are typed on the keyboard, or clicked.
class DigitInput extends StatelessWidget {
  const DigitInput({
    super.key,
    required this.controller,
    required this.length,
    required this.label,
    required this.onChanged,
    required this.cell,
    this.isSecret = false,
    this.focusNode,
    this.spacing = 12,
    this.message = '',
    this.messageHeight = 54,
  });

  static const _keyboardWidth = 340.0;

  final TextEditingController controller;
  final int length;

  /// See [DeskText.label].
  final String label;

  /// Called for what is typed here, not for what is put into [controller].
  final ValueChanged<String> onChanged;

  final DigitCell cell;

  /// See [DeskText.isHidden].
  final bool isSecret;

  /// Goes to where they are typed. Without one there is nothing else on the page.
  final FocusNode? focusNode;
  final double spacing;

  /// Stands below the digits, in a room of its own so that nothing moves when it comes.
  final String message;
  final double messageHeight;

  void _change(String digits) {
    controller.value = TextEditingValue(
      text: digits,
      // Where the keyboard goes on.
      selection: TextSelection.collapsed(offset: digits.length),
    );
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
  Widget build(BuildContext context) {
    final hasTextInput = ServicesScope.of(context).platform.hasTextInput;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasTextInput) _typedOver(_cells(isTyped: true)) else _cells(isTyped: false),
        SizedBox(
          height: messageHeight,
          child: Center(
            child: Text(message, style: TextStyles.body.copyWith(color: Palette.accent)),
          ),
        ),
        if (hasTextInput)
          DigitPad(onType: _type, onErase: _erase)
        else
          SizedBox(
            width: _keyboardWidth,
            child: TvKeyboard(layout: KeyboardLayout.digits, focusNode: focusNode, onType: _type, onErase: _erase),
          ),
      ],
    );
  }

  /// Smaller where a page is too narrow for so many beside each other.
  Widget _cells({required bool isTyped}) => Directionality(
    textDirection: TextDirection.ltr,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, focusNode]),
        builder: (context, _) {
          final digits = controller.text.characters;
          final next = isTyped && (focusNode?.hasFocus ?? true) ? digits.length : null;
          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: spacing,
            children: [for (var i = 0; i < length; i++) cell(digits.elementAtOrNull(i), isNext: i == next)],
          );
        },
      ),
    ),
  );

  /// The text itself is not to be seen, so that pasting, erasing and reading aloud work as in any other.
  Widget _typedOver(Widget cells) => GestureDetector(
    onTap: focusNode?.requestFocus,
    child: Stack(
      children: [
        cells,
        Positioned.fill(
          child: DeskText(
            controller: controller,
            label: label,
            focusNode: focusNode,
            onChanged: onChanged,
            isHidden: isSecret,
            isPrivate: true,
            isUnseen: true,
            formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(length)],
          ),
        ),
      ],
    ),
  );
}
