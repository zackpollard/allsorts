import 'package:flutter/widgets.dart';

import '../icons.dart';
import '../theme.dart';

/// Says whether something in a list is chosen, while someone chooses there.
class ChoiceMark extends StatelessWidget {
  const ChoiceMark({super.key, required this.isChosen});

  static const size = 28.0;
  static const _icon = 20.0;
  static const _line = 2.0;

  final bool isChosen;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: isChosen ? Palette.accent : Palette.scrim,
      shape: BoxShape.circle,
      border: isChosen ? null : Border.all(color: Palette.text, width: _line),
    ),
    child: isChosen ? const Icon(AppIcons.check, size: _icon, color: Palette.onFocus) : null,
  );
}

/// A picture with a [ChoiceMark] on it, and a frame once it is chosen.
class ChoicePicture extends StatelessWidget {
  const ChoicePicture({
    super.key,
    required this.isChosen,
    required this.radius,
    required this.isRound,
    required this.child,
  });

  static const _frame = 4.0;
  static const _inset = 8.0;

  final bool isChosen;
  final double radius;

  /// Whether nothing of the picture is left in its corners.
  final bool isRound;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (isChosen)
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: Palette.accent, width: _frame),
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
      Align(
        alignment: isRound ? AlignmentDirectional.bottomCenter : AlignmentDirectional.topStart,
        child: Padding(
          padding: const EdgeInsets.all(_inset),
          child: ChoiceMark(isChosen: isChosen),
        ),
      ),
    ],
  );
}
