import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'archives.dart';

void main() {
  group('readPictureSize', () {
    List<int> jpeg(List<int> segments) => [
      0xff,
      0xd8,
      ...segments,
      0xff,
      0xc0,
      0,
      17,
      8,
      0x01,
      0x90,
      0x02,
      0x58,
      3,
      0,
      0,
      0,
      0,
    ];
    List<int> turned(int orientation) => [
      0xff,
      0xe1,
      0,
      34,
      0x45,
      0x78,
      0x69,
      0x66,
      0,
      0,
      0x4d,
      0x4d,
      0,
      42,
      0,
      0,
      0,
      8,
      0,
      1,
      0x01,
      0x12,
      0,
      3,
      0,
      0,
      0,
      1,
      0,
      orientation,
      0,
      0,
      0,
      0,
      0,
      0,
    ]; //

    for (final (name, bytes, size) in <(String, List<int>, PictureSize?)>[
      ('png', newPicture(600, 400), (width: 600, height: 400)),
      ('gif', [0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x58, 0x02, 0x90, 0x01], (width: 600, height: 400)),
      ('jpeg', jpeg(const []), (width: 600, height: 400)),
      ('upright jpeg', jpeg(turned(3)), (width: 600, height: 400)),
      ('jpeg taken sideways', jpeg(turned(6)), (width: 400, height: 600)),
      (
        'webp',
        [
          ...ascii.encode('RIFF'),
          0,
          0,
          0,
          0,
          ...ascii.encode('WEBPVP8X'),
          10,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0x57,
          0x02,
          0,
          0x8f,
          0x01,
          0,
        ],
        (width: 600, height: 400),
      ),
      ('text', utf8.encode('<html>'), null),
      ('nothing', const [], null),
      ('jpeg that ends early', const [0xff, 0xd8, 0xff, 0xe0, 0, 16, 1], null),
    ]) {
      test('of a $name', () => expect(readPictureSize(Uint8List.fromList(bytes)), size));
    }

    test('never fails on broken pictures', () {
      final random = Random(4);
      final starts = [
        jpeg(turned(6)),
        newPicture(9, 9),
        ascii.encode('RIFF0000WEBPVP8L'),
        ascii.encode('BM'),
        ascii.encode('GIF89a'),
      ];
      for (var round = 0; round < 5000; round++) {
        final bytes = Uint8List.fromList([
          ...starts[round % starts.length].take(4 + random.nextInt(40)),
          for (var i = 0; i < random.nextInt(60); i++) random.nextInt(256),
        ]);
        readPictureSize(bytes);
      }
    });
  });
}
