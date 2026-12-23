import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'tv_keyboard.dart';

/// A line of text and what it is typed with. [controller] holds the text.
class TextInput extends StatelessWidget {
  const TextInput({
    super.key,
    required this.controller,
    this.onChanged,
    this.onDone,
    this.onLeave,
    this.focusNode,
    this.hint = '',
    this.isSecret = false,
    this.shortcuts = const [],
    this.layout = KeyboardLayout.full,
    this.gap = 26,
  });

  final TextEditingController controller;

  /// Called for what is typed here, not for what is put into [controller].
  final ValueChanged<String>? onChanged;

  /// See [TvKeyboard.onDone].
  final VoidCallback? onDone;

  /// See [TvKeyboard.onLeave].
  final bool Function()? onLeave;
  final FocusNode? focusNode;

  /// Stands there while there is no text.
  final String hint;

  /// Shows only how long the text is.
  final bool isSecret;
  final List<String> shortcuts;
  final KeyboardLayout layout;
  final double gap;

  void _change(String text) {
    controller.text = text;
    onChanged?.call(text);
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: gap,
    children: [
      ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => _Field(value: isSecret ? '•' * value.text.length : value.text, hint: hint),
      ),
      TvKeyboard(
        layout: layout,
        focusNode: focusNode,
        shortcuts: shortcuts,
        onType: (text) => _change(controller.text + text),
        onErase: () => _change(controller.text.characters.skipLast(1).string),
        onDone: onDone,
        onLeave: onLeave,
      ),
    ],
  );
}

/// Shows what has been typed so far, always keeping the end in view.
class _Field extends StatelessWidget {
  const _Field({required this.value, required this.hint});

  final String value;
  final String hint;

  @override
  Widget build(BuildContext context) => Directionality(
    // Our keyboard types from left to right.
    textDirection: TextDirection.ltr,
    child: Container(
      height: 58,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(Sizes.radius),
        border: Border.all(color: Palette.surfaceRaised, width: 2),
      ),
      child: Row(
        children: [
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Text(value, style: TextStyles.heading, maxLines: 1),
            ),
          ),
          Container(width: 2, height: 26, margin: const EdgeInsets.only(left: 2, right: 8), color: Palette.accent),
          if (value.isEmpty) Text(hint, style: TextStyles.heading.copyWith(color: Palette.textMuted)),
        ],
      ),
    ),
  );
}
