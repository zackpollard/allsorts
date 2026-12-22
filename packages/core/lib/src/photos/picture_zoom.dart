import 'dart:math';

/// Which part of a picture the screen shows. Starts with all of it, as large as fits.
class PictureZoom {
  const PictureZoom({
    required this.pictureWidth,
    required this.pictureHeight,
    required this.screenWidth,
    required this.screenHeight,
    this.level = 0,
    this.x = 0,
    this.y = 0,
  });

  /// The picture itself, in any unit. Only its shape counts.
  final double pictureWidth;
  final double pictureHeight;
  final double screenWidth;
  final double screenHeight;

  /// How often it was brought closer.
  final int level;

  /// The part shown, from -1 at the left or top edge to 1 at the other.
  final double x;
  final double y;

  static const _levels = 2;

  /// Pictures shaped much unlike the screen are first brought to fill it.
  static const _firstScale = 2.0;
  static const _step = 1 / 3;

  bool get isClose => level > 0;

  /// How much larger than when all of it is shown.
  double get scale => isClose ? max(_firstScale, _cover) * pow(2, level - 1) : 1;

  /// How far the picture is moved from the middle, in widths and heights of the screen.
  ({double x, double y}) get offset => (x: -x * _spareX / screenWidth / 2, y: -y * _spareY / screenHeight / 2);

  double get _fit => min(screenWidth / pictureWidth, screenHeight / pictureHeight);

  double get _cover => max(screenWidth / pictureWidth, screenHeight / pictureHeight) / _fit;

  /// How much of the picture does not fit on the screen.
  double get _spareX => max(0, pictureWidth * _fit * scale - screenWidth);

  double get _spareY => max(0, pictureHeight * _fit * scale - screenHeight);

  /// The next step closer, and after the last one all of it again. [x] and [y] say where to begin.
  PictureZoom closer({double x = 0, double y = 0}) => switch (level) {
    0 => _copyWith(level: 1, x: x, y: y),
    < _levels => _copyWith(level: level + 1, x: this.x, y: this.y),
    _ => reset(),
  };

  PictureZoom reset() => _copyWith(level: 0, x: 0, y: 0);

  /// Moves the screen over the picture, a third of the screen at a time.
  PictureZoom move({int right = 0, int down = 0}) => _copyWith(
    level: level,
    x: _spareX == 0 ? 0 : (x + right * _step * 2 * screenWidth / _spareX).clamp(-1, 1),
    y: _spareY == 0 ? 0 : (y + down * _step * 2 * screenHeight / _spareY).clamp(-1, 1),
  );

  PictureZoom _copyWith({required int level, required double x, required double y}) => PictureZoom(
    pictureWidth: pictureWidth,
    pictureHeight: pictureHeight,
    screenWidth: screenWidth,
    screenHeight: screenHeight,
    level: level,
    x: x,
    y: y,
  );
}
