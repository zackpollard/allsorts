import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Lays everything out on a canvas 1280 units wide and scales it to the screen. A narrower canvas makes everything
/// on it larger: texts, pictures and buttons alike. Where the screen is wider than a TV the canvas is too, because pages
/// need the height.
class TvCanvas extends StatelessWidget {
  const TvCanvas({super.key, this.displaySize = DisplaySize.normal, required this.child});

  static const _widths = {
    DisplaySize.normal: Sizes.canvasWidth,
    DisplaySize.larger: 1120.0,
    DisplaySize.largest: 1000.0,
  };

  final DisplaySize displaySize;
  final Widget child;

  /// How much lower the canvas is than in the normal size. Large pictures give way by this, so that the words beside
  /// them still fit.
  static double missingHeight(BuildContext context) => max(0, Sizes.canvasHeight - MediaQuery.sizeOf(context).height);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final narrowest = _widths[displaySize]!;
      final isWide = constraints.maxWidth * Sizes.canvasHeight > constraints.maxHeight * Sizes.canvasWidth;
      final width = isWide
          ? narrowest * Sizes.canvasHeight / Sizes.canvasWidth * constraints.maxWidth / constraints.maxHeight
          : narrowest;
      final scale = constraints.maxWidth / width;
      final size = Size(width, constraints.maxHeight / scale);
      final media = MediaQuery.of(context);
      return FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: size,
          child: MediaQuery(
            data: media.copyWith(
              size: size,
              devicePixelRatio: media.devicePixelRatio * scale,
              textScaler: TextScaler.noScaling,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}
