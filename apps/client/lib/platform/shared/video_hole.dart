import 'dart:ui' show FlutterView;

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../picture_area.dart';
import '../../theme.dart';

/// For players that show the video on a layer behind the app. This leaves a hole for it, and paints the bars.
class VideoHole extends StatelessWidget {
  const VideoHole({super.key, required this.picture, required this.shape, this.onFrame});

  /// The size of the picture. Null while there is none.
  final ValueListenable<Size?> picture;
  final ValueListenable<PictureShape> shape;

  /// Hears where in the window all of this is, in points of the display, each time it is somewhere else. Null where a
  /// video always fills the screen.
  final ValueChanged<Rect>? onFrame;

  @override
  Widget build(BuildContext context) {
    final hole = ListenableBuilder(
      listenable: Listenable.merge([picture, shape]),
      builder: (context, _) => CustomPaint(painter: _HolePainter(picture.value, shape.value), size: Size.infinite),
    );
    return onFrame == null ? hole : _Framed(onFrame: onFrame!, view: View.of(context), child: hole);
  }
}

/// The part of the window that is the [frame] of a video, in units of the window instead of points of the display. Null
/// while that is all of it, which systems follow by themselves when the window changes.
Rect? partOfWindow(Rect? frame) {
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  final Size(:width, :height) = view.physicalSize;
  bool isNear(double one, double other) => (one - other).abs() < 0.5;
  if (frame == null ||
      isNear(frame.left, 0) && isNear(frame.top, 0) && isNear(frame.right, width) && isNear(frame.bottom, height)) {
    return null;
  }

  return frame.topLeft / view.devicePixelRatio & frame.size / view.devicePixelRatio;
}

class _HolePainter extends CustomPainter {
  const _HolePainter(this.picture, this.shape);

  final Size? picture;
  final PictureShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Offset.zero & size;
    canvas.drawRect(screen, Paint()..color = Palette.background);
    if (picture case final Size picture) {
      final area = pictureArea(picture: picture, screen: size, shape: shape);
      canvas.drawRect(area.intersect(screen), Paint()..blendMode = BlendMode.clear);
    }
  }

  @override
  bool shouldRepaint(_HolePainter old) => old.picture != picture || old.shape != shape;
}

/// Tells where it is. That is known once everything around it has its place.
class _Framed extends SingleChildRenderObjectWidget {
  const _Framed({required this.onFrame, required this.view, required super.child});

  final ValueChanged<Rect> onFrame;
  final FlutterView view;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFramed(onFrame, view);

  @override
  void updateRenderObject(BuildContext context, _RenderFramed renderObject) => renderObject
    ..onFrame = onFrame
    ..view = view;
}

class _RenderFramed extends RenderProxyBox {
  _RenderFramed(this.onFrame, this.view);

  ValueChanged<Rect> onFrame;
  FlutterView view;
  Rect? _frame;
  bool _isAsking = false;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (!_isAsking) {
      _isAsking = true;
      SchedulerBinding.instance.addPostFrameCallback((_) => _tell());
    }
  }

  void _tell() {
    _isAsking = false;
    if (!attached) {
      return;
    }

    final place = MatrixUtils.transformRect(getTransformTo(null), Offset.zero & size);
    final frame = place.topLeft * view.devicePixelRatio & place.size * view.devicePixelRatio;
    if (frame != _frame) {
      onFrame(_frame = frame);
    }
  }
}
