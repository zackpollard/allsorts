import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'styled_letters.dart';

/// Works out what the pieces of styled subtitles cover on the canvas of their file.
class StyledGeometry {
  StyledGeometry(this.stage, {required this.detail, required this.dot});

  final StyledStage stage;
  final StyledDetail detail;

  /// How long a dot of the screen is.
  final double dot;

  /// What brings a glow as far as other players do.
  static final _glow = 2 / sqrt(log(256));

  /// What is closer to the eye lies beside the screen, or would fill it many times over.
  static const _nearest = 1 / 16;

  /// What is larger than this, or leans over farther, is no picture any more and takes the engine seconds to draw.
  static const _mostPixels = 1 << 18;
  static const _mostLean = 1000;

  /// How far letters may reach out of their place, in parts of their height.
  static const overhang = 0.4;

  /// What a line covers with all that is around it. Null when nothing of it can be seen.
  Rect? measure(StyledSprite sprite) {
    Rect? all;
    for (final segment in sprite.block.segments) {
      final extent = measureSegment(sprite, segment);
      if (extent != null) {
        final shadow = extent.shift(shadowOf(segment.pen));
        all = all?.expandToInclude(extent).expandToInclude(shadow) ?? extent.expandToInclude(shadow);
      }
    }
    if (sprite.look.pen.edge == StyledEdge.block) {
      final block = findBlock(sprite);
      return all?.expandToInclude(block) ?? block;
    }
    return all;
  }

  /// Null when nothing of it can be drawn.
  Rect? measureSegment(StyledSprite sprite, StyledSegment segment) {
    final pen = segment.pen;
    final (scaleX, scaleY) = scaleOf(segment);
    final Rect inner;
    if (segment.letters == null) {
      final StyledShape(:left, :top, :right, :bottom) = segment.shape;
      inner = Rect.fromLTRB(left * scaleX, top * scaleY, right * scaleX, bottom * scaleY);
    } else {
      final margin = segment.em * overhang;
      inner = Rect.fromLTRB(
        0,
        0,
        segment.width,
        segment.reach.ascent + segment.reach.descent,
      ).inflate(margin * max(pen.scaleX, pen.scaleY));
    }
    final matrix = findMatrix(sprite, segment);
    if (matrix == null) {
      return null;
    }

    final outer = EdgeInsets.symmetric(horizontal: edgeX(pen), vertical: edgeY(pen)).inflateRect(inner);
    final extent = _project(matrix, outer)?.inflate(sigmaOf(pen) * 3 + 2 * dot);
    // Turned away from the eye, even what has no end takes little room.
    return extent != null && max(outer.longestSide, extent.longestSide) <= _mostPixels * dot ? extent : null;
  }

  static List<Offset> _cornersOf(Rect rect) => [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft];

  /// From the eye, where it is 0. What is flat on the screen is 1 away.
  static double _measureDepth(Float64List matrix, Offset point) =>
      matrix[3] * point.dx + matrix[7] * point.dy + matrix[15];

  static bool isInFront(Float64List matrix, Rect rect) =>
      _cornersOf(rect).every((corner) => _measureDepth(matrix, corner) > 0);

  /// Where [rect] is to be seen, without what is behind the eye. Null when that is all of it.
  static Rect? _project(Matrix4 matrix, Rect rect) {
    final corners = _cornersOf(rect);
    final depths = [for (final corner in corners) _measureDepth(matrix.storage, corner)];
    if (depths.every((depth) => depth >= _nearest)) {
      return MatrixUtils.transformRect(matrix, rect);
    }

    Rect? all;
    void take(Offset point) {
      final place = MatrixUtils.transformPoint(matrix, point) & Size.zero;
      all = all?.expandToInclude(place) ?? place;
    }

    for (var i = 0; i < corners.length; i++) {
      final next = (i + 1) % corners.length;
      final (depth, nextDepth) = (depths[i], depths[next]);
      if (depth >= _nearest) {
        take(corners[i]);
      }
      if (depth >= _nearest != nextDepth >= _nearest) {
        take(Offset.lerp(corners[i], corners[next], (_nearest - depth) / (nextDepth - depth))!);
      }
    }
    return all;
  }

  double edgeX(StyledPen pen) => pen.edgeX * stage.canvas.edgeX;

  double edgeY(StyledPen pen) => pen.edgeY * stage.canvas.edgeY;

  bool hasEdge(StyledPen pen) => pen.edgeX > 0 || pen.edgeY > 0;

  Offset shadowOf(StyledPen pen) => Offset(pen.shadowX * stage.canvas.edgeX, pen.shadowY * stage.canvas.edgeY);

  double sigmaOf(StyledPen pen) {
    if (detail != StyledDetail.full) {
      return 0;
    }

    final glow = pen.blur * _glow;
    // Going over it once is like a glow whose square is a half.
    return sqrt(glow * glow + pen.softness / 2) * stage.canvas.videoDot;
  }

  /// From the size that letters and shapes are kept in to the one they are drawn in.
  (double, double) scaleOf(StyledSegment segment) {
    final StyledSegment(:pen, :em, :letters, :shapeScale) = segment;
    final (x, y) = letters == null
        ? (shapeScale * stage.canvas.across, shapeScale)
        : (em / StyledScribe.em, em / StyledScribe.em);
    return (x * pen.scaleX, y * pen.scaleY);
  }

  /// From the upper left corner of a segment to its place, turned and leaning as it is. Null when it has no width or
  /// height left or leans over so far that nothing can be made out.
  Matrix4? findMatrix(StyledSprite sprite, StyledSegment segment) {
    final pen = segment.pen;
    if (pen.scaleX == 0 || pen.scaleY == 0) {
      return null;
    }

    final StyledSprite(:place, :center) = sprite;
    final top = segment.foot - segment.reach.ascent;
    if (!pen.isTurned) {
      return Matrix4.translationValues(place.x + segment.left, place.y + top, 0);
    }

    final shadow = shadowOf(pen);
    final (originX, originY) = (center.x - shadow.dx, center.y - shadow.dy);
    final (left, foot) = (place.x + segment.left - originX, place.y + segment.foot - originY);
    final (leanX, leanY) = (pen.leanX * pen.scaleX / pen.scaleY, pen.leanY * pen.scaleY / pen.scaleX);
    if (max(leanX.abs(), leanY.abs()) > _mostLean) {
      return null;
    }

    double sine(double degrees) => sin(degrees * pi / 180);
    double cosine(double degrees) => cos(degrees * pi / 180);
    final distance = stage.canvas.distance;
    // How far to the right, down and away each step to the right and down leads, and where the corner is.
    List<double> turn(double x, double y) {
      final (x2, y2) = (x * cosine(pen.angleZ) + y * sine(pen.angleZ), y * cosine(pen.angleZ) - x * sine(pen.angleZ));
      final (y3, z3) = (y2 * cosine(pen.angleX), -y2 * sine(pen.angleX));
      final (x4, z4) = (
        x2 * cosine(pen.angleY) - z3 * sine(pen.angleY),
        x2 * sine(pen.angleY) + z3 * cosine(pen.angleY),
      );
      return [x4, y3, z4 / distance];
    }

    final across = turn(1, leanY);
    final down = turn(leanX, 1);
    final ascent = segment.reach.ascent;
    final corner = turn(left, foot - ascent);
    final away = corner[2] + 1;
    return Matrix4(
      across[0] + originX * across[2],
      across[1] + originY * across[2],
      0,
      across[2], //
      down[0] + originX * down[2],
      down[1] + originY * down[2],
      0,
      down[2],
      0,
      0,
      1,
      0,
      corner[0] + originX * away,
      corner[1] + originY * away,
      0,
      away,
    );
  }

  Rect findBlock(StyledSprite sprite) {
    final StyledSprite(:block, :place) = sprite;
    final shadow = shadowOf(sprite.look.pen);
    return Rect.fromLTRB(
      place.x + block.left - block.edge.side - max(0, shadow.dx),
      place.y + block.top - block.edge.top - max(0, shadow.dy),
      place.x + block.right + block.edge.side + max(0, shadow.dx),
      place.y + block.bottom + block.edge.bottom + max(0, shadow.dy),
    );
  }
}
