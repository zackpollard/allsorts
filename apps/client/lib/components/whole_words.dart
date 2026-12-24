import 'package:flutter/widgets.dart';

import 'room_text.dart';

/// A name in large letters. They get smaller where a single word of it is wider than the page, because no word should be
/// taken apart. Only one that would be too small to read that way is.
class WholeWords extends StatelessWidget {
  const WholeWords(this.text, {super.key, required this.style, required this.maxLines});

  /// Sizes are rounded on the way to the screen.
  static const _slack = 0.99;
  static const _smallest = 0.5;

  final String text;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final widest = measureText(text, style, context, (text) => text.minIntrinsicWidth);
      final size = MediaQuery.textScalerOf(context).scale(style.fontSize!);
      return Text(
        text,
        style: style.copyWith(fontSize: size * (room.maxWidth * _slack / widest).clamp(_smallest, 1)),
        textScaler: TextScaler.noScaling,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}
