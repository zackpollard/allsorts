import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../theme.dart';

/// Shows where the remote is. The same everywhere, so it is never in doubt.
class FocusFrame extends StatelessWidget {
  const FocusFrame({super.key, required this.isFocused, required this.child, this.radius = Sizes.radius});

  final bool isFocused;
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: isFocused ? 1.06 : 1,
    duration: focusDuration,
    curve: Curves.easeOut,
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: isFocused
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: Palette.focus, width: 3, strokeAlign: BorderSide.strokeAlignOutside),
            )
          : const BoxDecoration(),
      child: child,
    ),
  );
}
