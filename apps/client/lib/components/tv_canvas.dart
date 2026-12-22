import 'package:flutter/widgets.dart';

import '../theme.dart';

/// Lays everything out on a canvas 1280 units wide and scales it to the screen.
class TvCanvas extends StatelessWidget {
  const TvCanvas({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = constraints.maxWidth / Sizes.canvasWidth;
      final size = Size(Sizes.canvasWidth, constraints.maxHeight / scale);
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
