import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../scope.dart';
import 'observe.dart';

/// Darkens the whole app while the screen shows a video in HDR, where white would blind people in a dark room.
///
/// It multiplies the colours that are there by a grey. So nothing becomes see-through, the video behind the app stays
/// as it is, and no layer of its own is needed.
class HdrShade extends StatelessWidget {
  const HdrShade({super.key, required this.session, required this.child});

  final Session? session;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (session case Session(:final player, :final preferences))
        IgnorePointer(
          child: ObserveAll(
            key: ObjectKey(session),
            [player.playback.isInHdr, preferences.hdrBrightness],
            builder: (context) => TweenAnimationBuilder(
              tween: Tween<double>(end: player.playback.isInHdr.value ? preferences.hdrBrightness.value / 100 : 1),
              duration: shadeDuration,
              builder: (context, brightness, _) => CustomPaint(painter: _ShadePainter(brightness)),
            ),
          ),
        ),
    ],
  );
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
