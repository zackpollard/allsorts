import 'package:flutter/widgets.dart';

import '../app_icon.dart';

/// The icon of the app, drawn as on a home screen.
class AppSign extends StatelessWidget {
  const AppSign({super.key, required this.icon, required this.size});

  final AppIcon icon;
  final double size;

  /// How round its corners are at that [size].
  static double radiusAt(double size) => size * appIconCorner / appIconSize;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radiusAt(size)),
    child: CustomPaint(size: Size.square(size), painter: _AppSignPainter(icon)),
  );
}

class _AppSignPainter extends CustomPainter {
  const _AppSignPainter(this.icon);

  final AppIcon icon;

  @override
  void paint(Canvas canvas, Size size) {
    const square = Rect.fromLTWH(0, 0, appIconSize, appIconSize);
    final sky = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [icon.skyTop, icon.skyBottom],
    );
    canvas.scale(size.width / appIconSize);
    canvas.drawRect(square, Paint()..shader = sky.createShader(square));
    for (final (part, colourIn) in appIconParts) {
      canvas.drawPath(part, Paint()..color = colourIn(icon));
    }
  }

  @override
  bool shouldRepaint(_AppSignPainter old) => icon != old.icon;
}
