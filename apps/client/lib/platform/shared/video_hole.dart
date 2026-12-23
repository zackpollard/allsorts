import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../picture_area.dart';

/// For players that show the video on a layer behind the app. This leaves a hole for it, and paints the bars.
class VideoHole extends StatelessWidget {
  const VideoHole({super.key, required this.picture, required this.shape});

  /// The size of the picture. Null while there is none.
  final ValueListenable<Size?> picture;
  final ValueListenable<PictureShape> shape;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([picture, shape]),
    builder: (context, _) => CustomPaint(painter: _HolePainter(picture.value, shape.value), size: Size.infinite),
  );
}

class _HolePainter extends CustomPainter {
  const _HolePainter(this.picture, this.shape);

  final Size? picture;
  final PictureShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Offset.zero & size;
    canvas.drawRect(screen, Paint()..color = const Color(0xFF000000));
    if (picture case final Size picture) {
      final area = pictureArea(picture: picture, screen: size, shape: shape);
      canvas.drawRect(area.intersect(screen), Paint()..blendMode = BlendMode.clear);
    }
  }

  @override
  bool shouldRepaint(_HolePainter old) => old.picture != picture || old.shape != shape;
}
