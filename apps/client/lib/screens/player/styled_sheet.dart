import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../picture_area.dart';
import 'styled_brush.dart';
import 'styled_geometry.dart';
import 'styled_letters.dart';

/// Where the canvas of a file lies on the screen.
class _Frame {
  _Frame(this.place, {required StyledCanvas canvas, required double pixelRatio})
    : scaleX = place.width / canvas.width,
      scaleY = place.height / canvas.height,
      _pixelRatio = pixelRatio;

  final Rect place;
  final double scaleX;
  final double scaleY;
  final double _pixelRatio;

  /// How many dots of the screen a dot of the canvas takes.
  double get pixelsX => scaleX * _pixelRatio;
  double get pixelsY => scaleY * _pixelRatio;

  Rect locate(StyledBox box) => Rect.fromLTRB(
    place.left + box.left * scaleX,
    place.top + box.top * scaleY,
    place.left + box.right * scaleX,
    place.top + box.bottom * scaleY,
  );
}

/// A line that has been drawn, kept to be shown again.
class _Picture {
  _Picture(StyledSprite sprite, this._frame, this._detail, {this.image, this.corner = Offset.zero, this.window})
    : madeAt = sprite.place,
      _block = sprite.block,
      _center = _centerOf(sprite);

  /// Null when it was only noted what was drawn.
  final ui.Image? image;

  /// In dots of the screen, from the upper left of the canvas.
  final Offset corner;

  /// What it was cut to, seen from the line. Null when nothing is gained by trying again with another one.
  final Rect? window;

  /// Where the line was then.
  final StyledPlace madeAt;
  final StyledBlock _block;
  final StyledPlace _center;
  final _Frame _frame;
  final StyledDetail _detail;

  int get size => image == null ? 0 : image!.width * image!.height;

  /// Turned letters look different once they are elsewhere around the same point.
  static StyledPlace _centerOf(StyledSprite sprite) =>
      (x: sprite.center.x - sprite.place.x, y: sprite.center.y - sprite.place.y);

  bool _isOf(StyledSprite sprite) => identical(sprite.block, _block);

  /// Whether the line has moved around its centre since.
  bool isTurned(StyledSprite sprite) => _isOf(sprite) && _centerOf(sprite) != _center;

  /// Whether the line still looks like this, wherever it is.
  bool looksLike(StyledSprite sprite, _Frame frame, StyledDetail detail) =>
      _isOf(sprite) &&
      _centerOf(sprite) == _center &&
      detail == _detail &&
      frame.pixelsX == _frame.pixelsX &&
      frame.pixelsY == _frame.pixelsY;
}

/// The lines on screen. Those that stay as they are are drawn once and kept as pictures, so that a glow in one corner
/// costs nothing while something moves in another.
class StyledSheet extends ChangeNotifier {
  StyledSheet(this._stage, this._scribe);

  final StyledStage _stage;
  final StyledScribe _scribe;
  List<StyledSprite> _sprites = const [];
  final _pictures = <StyledLine, _Picture>{};

  /// What looks the same for less than this, in milliseconds, is drawn as it comes.
  static const _shortStay = 100;

  /// How much room all pictures may take, in screens.
  static const _mostScreens = 4;

  /// Devices refuse pictures whose sides are longer than this, in dots of the screen.
  static const _longestSide = 4096;

  void show(List<StyledSprite> sprites) {
    if (!listEquals(sprites, _sprites)) {
      _sprites = sprites;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _pictures.keys.toList().forEach(_forget);
    super.dispose();
  }

  void _forget(StyledLine line) => _pictures.remove(line)?.image?.dispose();

  /// Draws all lines over the video, which lies at [video]. Those without a place of their own keep to what is [free].
  void paint(Canvas canvas, {required Rect video, required Rect free, required double pixelRatio}) {
    final shown = {for (final sprite in _sprites) sprite.line};
    _pictures.keys.where((line) => !shown.contains(line)).toList().forEach(_forget);
    final frame = _Frame(video, canvas: _stage.canvas, pixelRatio: pixelRatio);
    final fittings = {
      for (final isLow in [true, false]) isLow: _fit(frame, free: free, isLow: isLow),
    };
    for (final sprite in _sprites) {
      canvas.save();
      if (sprite.isMovable) {
        final Fitting(:offset, :scale) = fittings[sprite.isLow]!;
        canvas
          ..translate(offset.dx, offset.dy)
          ..scale(scale);
      } else {
        canvas.clipRect(video);
      }
      canvas
        ..translate(video.left, video.top)
        ..scale(frame.scaleX, frame.scaleY);
      _clip(canvas, sprite.look);
      canvas.translate(0, sprite.shift);
      _draw(canvas, sprite, frame);
      canvas.restore();
    }
  }

  Fitting _fit(_Frame frame, {required Rect free, required bool isLow}) {
    final boxes = [
      for (final sprite in _sprites)
        // What runs out of the video is meant to.
        if (sprite.isMovable && sprite.isLow == isLow)
          if (frame.locate(sprite.box).intersect(frame.place) case final box when !box.isEmpty) box,
    ];
    return boxes.isEmpty ? const Fitting() : fitGroup(boxes.reduce((a, b) => a.expandToInclude(b)), free: free);
  }

  void _clip(Canvas canvas, StyledLook look) {
    final StyledCanvas(:width, :height, :across) = _stage.canvas;
    final StyledLook(:window, :stencil, :scroll) = look;
    if (window != null) {
      canvas.clipRect(
        Rect.fromLTRB(window.left * across, window.top, window.right * across, window.bottom),
        clipOp: look.isWindowInverted ? ui.ClipOp.difference : ui.ClipOp.intersect,
        doAntiAlias: false,
      );
    }
    if (stencil != null) {
      final inner = _scribe
          .outline(_stage.readShape(stencil.commands))
          .transform(Matrix4.diagonal3Values(stencil.scale * across, stencil.scale, 1).storage);
      final all = Path()..addRect(Rect.fromLTWH(0, 0, width, height));
      canvas.clipPath(look.isStencilInverted ? Path.combine(PathOperation.difference, all, inner) : inner);
    }
    if (scroll != null && (scroll.direction == StyledScrolling.up || scroll.direction == StyledScrolling.down)) {
      canvas.clipRect(Rect.fromLTRB(0, scroll.top, width, scroll.bottom), doAntiAlias: false);
    }
  }

  void _draw(Canvas canvas, StyledSprite sprite, _Frame frame) {
    final paint = Paint()
      ..color = Color.fromARGB(255 - sprite.look.fade, 0, 0, 0)
      ..filterQuality = FilterQuality.low;
    if (sprite.look.fade == 255) {
      return;
    }

    final picture = _findPicture(sprite, frame);
    if (picture.image case final ui.Image image) {
      canvas
        ..translate(sprite.place.x - picture.madeAt.x, sprite.place.y - picture.madeAt.y)
        ..scale(1 / frame.pixelsX, 1 / frame.pixelsY)
        ..drawImage(image, picture.corner, paint);
      return;
    }

    final geometry = _measureIn(frame);
    final brush = StyledBrush(canvas, geometry, _scribe);
    if (sprite.look.fade == 0) {
      brush.paint(sprite);
    } else if (geometry.measure(sprite) case final Rect extent) {
      canvas.saveLayer(extent, paint);
      brush.paint(sprite);
      canvas.restore();
    }
  }

  StyledGeometry _measureIn(_Frame frame) => StyledGeometry(_stage, dot: 1 / frame.pixelsY);

  _Picture _findPicture(StyledSprite sprite, _Frame frame) {
    final known = _pictures[sprite.line];
    final seen = _findWindow(sprite);
    final isAlike = known != null && known.looksLike(sprite, frame, _stage.detail);
    if (isAlike && (known.window == null || known.window == seen)) {
      return known;
    }

    _forget(sprite.line);
    final isTurning = known != null && known.isTurned(sprite);
    // A line that is seen through a window that moves is drawn as a whole.
    final window = isTurning ? Rect.zero : (isAlike ? null : seen);
    final picture = isTurning || sprite.lasting < _shortStay ? null : _takePicture(sprite, frame, window: window);
    return _pictures[sprite.line] = picture ?? _Picture(sprite, frame, _stage.detail, window: window);
  }

  /// All of a line that can be seen, from where the line is.
  Rect _findWindow(StyledSprite sprite) {
    final StyledCanvas(:width, :height, :across) = _stage.canvas;
    final StyledSprite(:look, :place, :shift) = sprite;
    var window = Rect.fromLTWH(0, 0, width, height);
    if (look.window case final StyledBox box when !look.isWindowInverted) {
      window = window.intersect(Rect.fromLTRB(box.left * across, box.top, box.right * across, box.bottom));
    }
    return window.shift(Offset(-place.x, -place.y - shift));
  }

  /// Null when it would be too large.
  _Picture? _takePicture(StyledSprite sprite, _Frame frame, {required Rect? window}) {
    final geometry = _measureIn(frame);
    final StyledCanvas(:width, :height) = _stage.canvas;
    final all = geometry.measure(sprite) ?? Rect.zero;
    final seen = window == null ? all : all.intersect(window.shift(Offset(sprite.place.x, sprite.place.y)));
    if (seen.isEmpty) {
      return null;
    }

    final area = Rect.fromLTRB(
      (seen.left * frame.pixelsX).floorToDouble(),
      (seen.top * frame.pixelsY).floorToDouble(),
      (seen.right * frame.pixelsX).ceilToDouble(),
      (seen.bottom * frame.pixelsY).ceilToDouble(),
    );
    final screen = width * frame.pixelsX * height * frame.pixelsY;
    final room = screen * _mostScreens - _pictures.values.fold(0, (sum, picture) => sum + picture.size);
    final size = area.width * area.height;
    if (area.longestSide > _longestSide || size > screen * 1.1 || size > room) {
      return null;
    }

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..translate(-area.left, -area.top)
      ..scale(frame.pixelsX, frame.pixelsY);
    StyledBrush(canvas, geometry, _scribe).paint(sprite);
    final drawing = recorder.endRecording();
    final image = drawing.toImageSync(area.width.round(), area.height.round());
    drawing.dispose();
    return _Picture(
      sprite,
      frame,
      _stage.detail,
      image: image,
      corner: area.topLeft,
      window: seen == all ? null : window,
    );
  }
}
