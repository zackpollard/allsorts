import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';

/// Shows a part of a picture larger, and glides from one part to the next.
class ZoomBox extends StatelessWidget {
  const ZoomBox({super.key, required this.zoom, this.isHeld = false, required this.child});

  /// Null while the shape of the picture is not known.
  final PictureZoom? zoom;

  /// Whether fingers are on it, which it follows without gliding.
  final bool isHeld;

  /// Fills the screen with the picture in the middle.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = isHeld ? Duration.zero : scrollDuration;
    return AnimatedSlide(
      offset: Offset(zoom?.offset.x ?? 0, zoom?.offset.y ?? 0),
      duration: duration,
      curve: Curves.easeOutCubic,
      child: AnimatedScale(scale: zoom?.scale ?? 1, duration: duration, curve: Curves.easeOutCubic, child: child),
    );
  }
}
