import 'package:flutter/widgets.dart';

/// One line whose words get smaller before the end of them is cut off, for where somebody wants all texts large.
class FittedLine extends StatelessWidget {
  const FittedLine(this.text, {super.key, required this.style});

  /// Nobody who wants large texts reads any smaller ones.
  static const _smallest = 0.65;

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: room.maxWidth / _smallest),
        child: Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ),
  );
}
