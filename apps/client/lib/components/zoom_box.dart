import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';

/// Shows a part of a picture larger, and glides from one part to the next.
class ZoomBox extends StatelessWidget {
  const ZoomBox({super.key, required this.zoom, required this.child});

  /// Null while the shape of the picture is not known.
  final PictureZoom? zoom;

  /// Fills the screen with the picture in the middle.
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSlide(
    offset: Offset(zoom?.offset.x ?? 0, zoom?.offset.y ?? 0),
    duration: scrollDuration,
    curve: Curves.easeOutCubic,
    child: AnimatedScale(scale: zoom?.scale ?? 1, duration: scrollDuration, curve: Curves.easeOutCubic, child: child),
  );
}
