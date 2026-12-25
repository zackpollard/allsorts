import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../theme.dart';

/// Appears only when the wait is long enough to wonder about.
class Spinner extends StatefulWidget {
  const Spinner({super.key, this.size = 48, this.color = Palette.accent});

  final double size;
  final Color color;

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner> with SingleTickerProviderStateMixin {
  static const _turn = Duration(milliseconds: 900);

  late final _turning = AnimationController(vsync: this, duration: _turn)..repeat();
  late final Future<void> _isDue = Future.delayed(spinnerDelay);

  @override
  void dispose() {
    _turning.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _isDue,
    builder: (context, due) => due.connectionState != ConnectionState.done
        ? SizedBox.square(dimension: widget.size)
        : RotationTransition(
            turns: _turning,
            child: CustomPaint(size: Size.square(widget.size), painter: _ArcPainter(widget.color)),
          ),
  );
}

class _ArcPainter extends CustomPainter {
  const _ArcPainter(this.color);

  static const _width = 4.0;

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawArc(
    (Offset.zero & size).deflate(_width / 2),
    0,
    pi * 1.4,
    false,
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _width,
  );

  @override
  bool shouldRepaint(_ArcPainter old) => color != old.color;
}
