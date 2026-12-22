import 'package:flutter/widgets.dart';

/// Darkens everything beneath it to a share of its brightness.
///
/// It multiplies the colours that are there by a grey. So nothing becomes see-through, a video behind the app stays
/// as it is, and no layer of its own is needed.
class Shade extends StatelessWidget {
  const Shade({super.key, required this.brightness});

  /// From 0 to 1, which changes nothing.
  final double brightness;

  @override
  Widget build(BuildContext context) => IgnorePointer(child: CustomPaint(painter: _ShadePainter(brightness)));
}

class _ShadePainter extends CustomPainter {
  const _ShadePainter(this.brightness);

  final double brightness;

  @override
  void paint(Canvas canvas, Size size) {
    if (brightness == 1) {
      return;
    }

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = Color.from(alpha: 1, red: brightness, green: brightness, blue: brightness)
        ..blendMode = BlendMode.modulate,
    );
  }

  @override
  bool shouldRepaint(_ShadePainter old) => old.brightness != brightness;
}
