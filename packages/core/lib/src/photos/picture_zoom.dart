import 'dart:math';

/// Which part of a picture the screen shows. Starts with all of it, as large as fits. A remote goes closer in steps, and
/// fingers as far as they like.
class PictureZoom {
  const PictureZoom({
    required this.pictureWidth,
    required this.pictureHeight,
    required this.screenWidth,
    required this.screenHeight,
    this.scale = 1,
    this.x = 0,
    this.y = 0,
  });

  /// The picture itself, in any unit. Only its shape counts.
  final double pictureWidth;
  final double pictureHeight;
  final double screenWidth;
  final double screenHeight;

  /// How much larger than when all of it is shown.
  final double scale;

  /// The part shown, from -1 at the left or top edge to 1 at the other.
  final double x;
  final double y;

  /// Pictures shaped much unlike the screen are first brought to fill it.
  static const _firstScale = 2.0;
  static const _step = 1 / 3;

  bool get isClose => scale > 1;

  /// How far the picture is moved from the middle, in widths and heights of the screen.
  ({double x, double y}) get offset => (x: _movedX / screenWidth, y: _movedY / screenHeight);

  /// The same in units of the screen.
  double get _movedX => -x * _spareX / 2;

  double get _movedY => -y * _spareY / 2;

  double get _fit => min(screenWidth / pictureWidth, screenHeight / pictureHeight);

  double get _cover => max(screenWidth / pictureWidth, screenHeight / pictureHeight) / _fit;

  double get _first => max(_firstScale, _cover);

  double get _closest => _first * 2;

  /// How much of the picture does not fit on the screen.
  double get _spareX => max(0, pictureWidth * _fit * scale - screenWidth);

  double get _spareY => max(0, pictureHeight * _fit * scale - screenHeight);

  /// The next step closer, and after the last one all of it again. [x] and [y] say where to begin.
  PictureZoom closer({double x = 0, double y = 0}) => switch (scale) {
    _ when !isClose => _copyWith(scale: _first, x: x, y: y),
    final scale when scale < _first => _copyWith(scale: _first, x: this.x, y: this.y),
    final scale when scale < _closest => _copyWith(scale: _closest, x: this.x, y: this.y),
    _ => reset(),
  };

  PictureZoom reset() => _copyWith(scale: 1, x: 0, y: 0);

  /// Moves the screen over the picture, a third of the screen at a time.
  PictureZoom move({int right = 0, int down = 0}) =>
      pull(right: -right * _step * screenWidth, down: -down * _step * screenHeight);

  /// The picture goes along with a finger, as far as it reaches. In units of the screen.
  PictureZoom pull({double right = 0, double down = 0}) => _placed(_movedX + right, _movedY + down);

  /// Larger by [factor], or smaller. What is [right] of the middle of the screen and [down] from it stays there, as far
  /// as the picture reaches.
  PictureZoom by(double factor, {required double right, required double down}) {
    final next = (scale * factor).clamp(1.0, _closest);
    final change = next / scale;
    return _copyWith(
      scale: next,
      x: 0,
      y: 0,
    )._placed(right - (right - _movedX) * change, down - (down - _movedY) * change);
  }

  /// All of it, or a step closer around a place that someone touched twice.
  PictureZoom toggle({required double right, required double down}) =>
      isClose ? reset() : by(_first, right: right, down: down);

  /// The same part on a screen of another shape.
  PictureZoom turned({required double screenWidth, required double screenHeight}) => PictureZoom(
    pictureWidth: pictureWidth,
    pictureHeight: pictureHeight,
    screenWidth: screenWidth,
    screenHeight: screenHeight,
    scale: scale,
    x: x,
    y: y,
  );

  /// Whether a finger that goes to the right, or else to the left, finds more of the picture there.
  bool canPull({required bool isRight}) => _spareX > 0 && (isRight ? x > -1 : x < 1);

  PictureZoom _placed(double movedX, double movedY) => _copyWith(
    scale: scale,
    x: _spareX == 0 ? 0 : (-movedX * 2 / _spareX).clamp(-1, 1),
    y: _spareY == 0 ? 0 : (-movedY * 2 / _spareY).clamp(-1, 1),
  );

  PictureZoom _copyWith({required double scale, required double x, required double y}) => PictureZoom(
    pictureWidth: pictureWidth,
    pictureHeight: pictureHeight,
    screenWidth: screenWidth,
    screenHeight: screenHeight,
    scale: scale,
    x: x,
    y: y,
  );
}
