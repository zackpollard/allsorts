import 'package:flutter/widgets.dart';

import '../constants.dart';
import 'motion.dart';

/// Slides the next page in while it pushes the one before it out, or has them fade for whoever wants less movement on this
/// device. [child] needs a key of its own for every page.
class PageTurner extends StatelessWidget {
  const PageTurner({
    super.key,
    required this.direction,
    required this.textDirection,
    required this.child,
    this.axis = Axis.horizontal,
    this.isAnimated = true,
  });

  /// 1 when going on, -1 when going back.
  final int direction;

  /// Which side the next page comes from.
  final TextDirection textDirection;
  final Axis axis;
  final bool isAnimated;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fades = wantsLessMotion(context);
    return AnimatedSwitcher(
      duration: isAnimated ? scrollDuration : Duration.zero,
      switchInCurve: Curves.easeOutCubic,
      // Runs backwards, and has to keep up with the page that comes in.
      switchOutCurve: Curves.easeOutCubic.flipped,
      layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
      transitionBuilder: (page, animation) => fades
          ? FadeTransition(opacity: animation, child: page)
          : SlideTransition(
              textDirection: textDirection,
              position: animation.drive(
                Tween(
                  begin: _aside(isNext: page.key == child.key),
                  end: Offset.zero,
                ),
              ),
              child: page,
            ),
      child: child,
    );
  }

  Offset _aside({required bool isNext}) {
    final distance = (isNext ? direction : -direction).toDouble();
    return axis == Axis.horizontal ? Offset(distance, 0) : Offset(0, distance);
  }
}
