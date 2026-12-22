import 'package:client/picture_area.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('displaySize', () {
    const wide = 16 / 9;
    for (final (name, stored, aspectRatio, shown) in [
      ('a DVD from Europe', const Size(720, 576), wide, const Size(1024, 576)),
      ('a DVD from America', const Size(720, 480), wide, const Size(480 * wide, 480)),
      ('an old programme', const Size(720, 576), 4 / 3, const Size(768, 576)),
      ('an HD broadcast', const Size(1440, 1080), wide, const Size(1920, 1080)),
      ('a DVD the server has converted', const Size(1024, 576), wide, const Size(1024, 576)),
      ('a film whose shape is rounded', const Size(1920, 804), 2.4, const Size(1920, 804)),
      ('a video of unknown shape', const Size(720, 576), null, const Size(720, 576)),
      ('a video of unknown size', Size.zero, wide, Size.zero),
    ]) {
      test('is right for $name', () {
        expect(displaySize(stored, aspectRatio: aspectRatio), within(distance: 0.01, from: shown));
      });
    }
  });

  group('pictureArea', () {
    const screen = Size(1920, 1080);
    for (final (picture, area) in [
      (const Size(3840, 2160), const Rect.fromLTWH(0, 0, 1920, 1080)),
      (const Size(1920, 800), const Rect.fromLTWH(0, 140, 1920, 800)),
      (const Size(720, 540), const Rect.fromLTWH(240, 0, 1440, 1080)),
      (Size.zero, const Rect.fromLTWH(0, 0, 1920, 1080)),
    ]) {
      test('fits $picture without stretching it', () {
        expect(pictureArea(picture: picture, screen: screen), area);
      });
    }

    test('fills the screen by cutting off edges or by stretching', () {
      Rect fill(PictureShape shape) => pictureArea(picture: const Size(1440, 1080), screen: screen, shape: shape);

      expect(fill(PictureShape.zoom), const Rect.fromLTWH(0, -180, 1920, 1440));
      expect(fill(PictureShape.stretch), Offset.zero & screen);
    });
  });
}
