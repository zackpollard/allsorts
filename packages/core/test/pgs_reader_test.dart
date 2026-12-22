import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'pgs_file.dart';

List<PgsCue> read(Uint8List bytes, {int step = 1 << 20}) {
  final sut = PgsReader();
  return [
    for (var at = 0; at < bytes.length; at += step)
      ...sut.add(Uint8List.sublistView(bytes, at, min(bytes.length, at + step))),
  ];
}

List<String> describe(List<PgsCue> cues) => [
  for (final cue in cues)
    '${cue.start.inMilliseconds} at ${cue.offset}: ${[for (final picture in cue.pictures) '${picture.left},${picture.top} ${show(picture)}']}',
];

void main() {
  test('shows a picture in its colours and at its place until the next one', () {
    final file = PgsFile()
      ..compose(1, [newPlace(7, left: 300, top: 900)])
      ..colors({1: discBlack, 2: discWhite, 3: discRed})
      ..picture(
        7,
        width: 5,
        height: 2,
        packed: packRows([
          [0, 1, 1, 1, 2],
          [3, 3, 0, 0, 2],
        ]),
      )
      ..end()
      ..clear(2.5);

    final cues = read(file.take());

    expect(cues.map((cue) => cue.start), const [Duration(seconds: 1), Duration(milliseconds: 2500)]);
    expect(cues.map((cue) => cue.isEntry), [true, false]);
    expect((cues.first.width, cues.first.height), (1920, 1080));
    final PgsPicture(:left, :top, :width, :height) = cues.first.pictures.single;
    expect((left, top, width, height), (300, 900, 5, 2));
    expect(show(cues.first.pictures.single), ['. black black black white', 'red red . . white']);
    expect(cues.last.pictures, isEmpty);
  });

  test('reads runs of every length', () {
    final rows = [
      for (final run in [1, 2, 3, 63, 64, 255, 256, 700]) [...List.filled(run, 1), ...List.filled(701 - run, 0)],
    ];
    final file = PgsFile()
      ..compose(1, [newPlace(0)])
      ..colors({1: discWhite})
      ..picture(0, width: 701, height: rows.length, packed: packRows(rows))
      ..end();

    expect(show(read(file.take()).single.pictures.single), [
      for (final row in rows) row.map((color) => color == 0 ? '.' : 'white').join(' '),
    ]);
  });

  test('keeps pictures and colours until it starts all over', () {
    final dot = packRows([
      [1],
    ]);
    final file = PgsFile()
      ..compose(1, [newPlace(1, left: 10)])
      ..colors({1: discWhite})
      ..picture(1, width: 1, height: 1, packed: dot)
      ..end()
      ..compose(2, [newPlace(1, left: 10), newPlace(2, left: 20)], isEntry: false)
      ..picture(2, width: 1, height: 1, packed: dot)
      ..end()
      ..compose(3, [newPlace(1, left: 10)], isEntry: false)
      ..colors({1: discRed})
      ..end()
      ..compose(4, [newPlace(1, left: 10)])
      ..colors({1: discWhite})
      ..end();

    final cues = read(file.take());

    expect(cues.map((cue) => [for (final picture in cue.pictures) (picture.left, show(picture).single)]), [
      [(10, 'white')],
      // Read before the change of colour, and not changed by it.
      [(10, 'white'), (20, 'white')],
      [(10, 'red')],
      isEmpty,
    ]);
  });

  test('uses the colours a composition names', () {
    final file = PgsFile()
      ..compose(1, [newPlace(0)], palette: 3)
      ..colors({1: discWhite})
      ..colors({1: discRed}, palette: 3)
      ..picture(0, width: 1, height: 1, packed: [1, 0, 0])
      ..end();

    expect(show(read(file.take()).single.pictures.single), ['red']);
  });

  test('lets through what is only half there', () {
    final file = PgsFile()
      ..compose(1, [newPlace(0)])
      ..colors({1: (light: 235, red: 128, blue: 128, cover: 51)})
      ..picture(0, width: 1, height: 1, packed: [1, 0, 0])
      ..end();

    expect(read(file.take()).single.pictures.single.unpack(), [51, 51, 51, 51]);
  });

  for (final (height, red) in [(1080, '[255, 1, 0, 255]'), (576, '[233, 0, 2, 255]')]) {
    test('reads colours as video of $height lines has them', () {
      final file = PgsFile(height: height)
        ..compose(1, [newPlace(0)])
        ..colors({1: discRed})
        ..picture(0, width: 1, height: 1, packed: [1, 0, 0])
        ..end();

      expect('${read(file.take()).single.pictures.single.unpack()}', red);
    });
  }

  test('cuts a part out of a picture', () {
    final file = PgsFile()
      ..compose(1, [newPlace(0, left: 50, top: 60, cut: (1, 1, 2, 2))])
      ..colors({1: discBlack, 2: discWhite, 3: discRed})
      ..picture(
        0,
        width: 4,
        height: 4,
        packed: packRows([
          [1, 1, 1, 1],
          [1, 2, 3, 1],
          [1, 3, 2, 1],
          [1, 1, 1, 1],
        ]),
      )
      ..end();

    final picture = read(file.take()).single.pictures.single;

    expect((picture.left, picture.top), (50, 60));
    expect(show(picture), ['white red', 'red white']);
  });

  test('puts a picture together that comes in parts', () {
    final file = PgsFile()
      ..compose(1, [newPlace(0)])
      ..colors({1: discWhite, 2: discRed})
      ..picture(
        0,
        width: 6,
        height: 2,
        packed: packRows([
          [1, 2, 1, 2, 1, 2],
          [2, 1, 2, 1, 2, 1],
        ]),
        parts: 3,
      )
      ..end();

    expect(show(read(file.take()).single.pictures.single), [
      'white red white red white red',
      'red white red white red white',
    ]);
  });

  test('leaves out what reaches past the screen', () {
    final file = PgsFile(width: 100, height: 50)
      ..compose(1, [newPlace(0, left: 98, top: 49), newPlace(0, left: 100)])
      ..colors({1: discWhite})
      ..picture(0, width: 4, height: 3, packed: packRows([for (var row = 0; row < 3; row++) List.filled(4, 1)]))
      ..end();

    expect(show(read(file.take()).single.pictures.single), ['white white']);
  });

  group('a file', () {
    final file = PgsFile();
    for (var i = 0; i < 6; i++) {
      file.block(i * 3 + 1, left: i * 10);
    }
    final bytes = file.take();
    final whole = describe(read(bytes));

    test('says the same in pieces of any size', () {
      for (final step in [1, 2, 13, 14, 100, 999]) {
        expect(describe(read(bytes, step: step)), whole, reason: 'in steps of $step');
      }
    });

    test('goes on after a part that is broken', () {
      final broken =
          (PgsFile()
                ..block(1)
                ..add(List.filled(500, 0x50))
                ..block(4, left: 77))
              .take();

      expect(read(broken).map((cue) => cue.pictures.firstOrNull?.left), [100, null, 77, null]);
    });

    test('drops what belongs to pictures that got lost', () {
      final broken =
          (PgsFile()
                ..block(1)
                ..add([1, 2, 3])
                ..compose(2, [newPlace(0)], isEntry: false)
                ..end())
              .take();

      expect(read(broken).last.pictures, isEmpty);
    });

    test('can be cut off anywhere', () {
      for (var end = 0; end < bytes.length; end += 7) {
        final cues = describe(read(Uint8List.sublistView(bytes, 0, end)));

        expect(cues, whole.take(cues.length));
      }
    });

    test('can hold anything', () {
      final random = Random(1);
      for (var round = 0; round < 400; round++) {
        final garbled = Uint8List.fromList(bytes);
        for (var i = 0; i < 1 + round ~/ 10; i++) {
          garbled[random.nextInt(garbled.length)] = random.nextInt(256);
        }

        for (final cue in read(garbled, step: 1 + random.nextInt(400))) {
          for (final picture in cue.pictures) {
            expect(picture.unpack(), hasLength(picture.width * picture.height * 4));
            expect(picture.left + picture.width, lessThanOrEqualTo(cue.width));
            expect(picture.top + picture.height, lessThanOrEqualTo(cue.height));
          }
        }
      }
    });

    test('cannot ask for a screen larger than any', () {
      final file = PgsFile(width: 65535, height: 65535)..block(1, width: 65535, height: 1);

      expect(read(file.take()).first.pictures, isEmpty);
    });
  });

  test('shows a picture as large as a screen, and none that is larger', () {
    PgsCue readOne(int width, int height) {
      final file = PgsFile(width: 4096, height: 2160)
        ..compose(1, [newPlace(0)])
        ..colors({1: discWhite})
        ..picture(0, width: width, height: height, packed: const [1])
        ..end();
      return read(file.take()).single;
    }

    expect(readOne(1920, 1080).pictures, hasLength(1));
    expect(readOne(4096, 2160).pictures, isEmpty);
  });

  test('begins in the middle with the first segment that is one', () {
    final file = PgsFile()..block(1);
    final start = file.length;
    file
      ..block(4)
      ..block(7);
    // The end of a picture, in which something looks like the beginning of a segment.
    final middle = [
      9,
      9,
      0x50,
      0x47,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      0x16,
      0,
      4,
      9,
      9,
      9,
      9,
      9,
      9,
      9,
      ...file.take().skip(start),
    ];

    final cues = PgsReader(at: start - 22, isInStep: false).add(Uint8List.fromList(middle));

    expect(cues.map((cue) => (cue.start.inSeconds, cue.isEntry)), [(4, true), (6, false), (7, true), (9, false)]);
    expect(cues.first.offset, start);
  });
}
