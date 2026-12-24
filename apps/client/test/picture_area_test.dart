import 'dart:convert';
import 'dart:io';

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

  // Each case is one for the copy of this in Swift as well, see tool/test_swift.sh.
  group('pictureArea', () {
    final cases = jsonDecode(File('test/picture_areas.json').readAsStringSync()) as List<Object?>;
    for (final about in cases.cast<Map<String, Object?>>()) {
      List<double> read(String key) => [for (final value in about[key]! as List<Object?>) (value! as num).toDouble()];

      test('finds the place for ${about['name']}', () {
        final [width, height] = read('picture');
        final [across, down] = read('room');
        final [x, y, wide, high] = read('area');
        final shape = PictureShape.values.byName(about['shape']! as String);

        final sut = pictureArea(picture: Size(width, height), screen: Size(across, down), shape: shape);

        expect(sut, Rect.fromLTWH(x, y, wide, high));
      });
    }
  });
}
