import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';

/// An address for phones to read off the screen.
class QrView extends StatefulWidget {
  const QrView(this.address, {super.key, required this.size});

  final String address;
  final double size;

  @override
  State<QrView> createState() => _QrViewState();
}

class _QrViewState extends State<QrView> {
  late QrCode _code = QrCode(widget.address);

  @override
  void didUpdateWidget(QrView old) {
    super.didUpdateWidget(old);
    if (widget.address != old.address) {
      _code = QrCode(widget.address);
    }
  }

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(widget.size), painter: _QrPainter(_code));
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.code);

  final QrCode code;

  @override
  void paint(Canvas canvas, Size size) {
    final light = Paint()..color = Palette.focus;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(Sizes.radius)), light);

    final square = size.width / (code.size + 2 * QrCode.margin);
    // Without smooth edges, which would leave light lines between the squares.
    final dark = Paint()
      ..color = Palette.black
      ..isAntiAlias = false;
    for (var y = 0; y < code.size; y++) {
      for (var x = 0; x < code.size; x++) {
        if (code.isDark(x, y)) {
          final corner = Offset(x + QrCode.margin.toDouble(), y + QrCode.margin.toDouble()) * square;
          canvas.drawRect(corner & Size.square(square), dark);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => code != old.code;
}
