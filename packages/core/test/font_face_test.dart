import 'dart:math';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'styled_file.dart';

FontFace _face(Uint8List bytes) => FontFace.readAll(bytes).single;

FontBook _book(List<Uint8List> fonts) => FontBook()..add(fonts.expand(FontFace.readAll));

void main() {
  test('A font says what it is called and how it looks', () {
    final sut = _face(
      newFont(family: 'My Font', fullName: 'My Font Bold', postScriptName: 'MyFont-Bold', weight: 700, isBold: true),
    );

    expect([...sut.families, ...sut.fullNames, sut.postScriptName], ['my font', 'my font bold', 'myfont-bold']);
    expect((sut.weight, sut.isBold, sut.isItalic, sut.isPostScript, sut.isSymbol), (700, true, false, false, false));
    expect(sut.reach, (ascent: 0.9, descent: 0.3));
    expect(sut.cellFoot, 0.12);
    expect(sut.underline, (top: 0.07, thickness: 0.06));
    expect(sut.strikeThrough, (top: -0.285, thickness: 0.05));
  });

  test('A font may be of the other kind, or full of signs', () {
    expect(_face(newFont(isPostScript: true)).isPostScript, isTrue);
    expect(_face(newFont(isSymbol: true)).isSymbol, isTrue);
  });

  test('A font hands its letters out once', () {
    final bytes = newFont();
    final sut = _face(bytes);

    expect(sut.takeBytes(), bytes);
    expect(sut.takeBytes(), isNull);
  });

  test('Fonts that share a file are taken apart', () {
    final sut = FontFace.readAll(newCollection([newFont(family: 'One', filling: 9), newFont(family: 'Two')]));

    expect(sut.map((face) => face.families.single), ['one', 'two']);
    final taken = _face(sut.first.takeBytes()!);
    expect((taken.families.single, taken.reach), ('one', sut.first.reach));
  });

  group('The font that is meant', () {
    for (final (name, family, weight, isItalic, expected) in [
      ('is the plain one', 'Test', 400, false, 'plain'),
      ('is the bold one', 'TEST', 700, false, 'bold'),
      ('is the one that leans', 'test', 400, true, 'italic'),
      ('may have the name of a single face', 'Test Heavy', 400, false, 'bold'),
      ('may be known by its inner name', 'test-italic', 400, false, 'italic'),
      ('is none with another name', 'Testing', 400, false, null),
    ]) {
      test(name, () {
        final sut = _book([
          newFont(fullName: 'Test Plain', postScriptName: 'plain'),
          newFont(fullName: 'Test Heavy', postScriptName: 'bold', weight: 700, isBold: true),
          newFont(fullName: 'Test Slanted', postScriptName: 'test-italic', isItalic: true),
        ]);

        final face = sut.find(family, weight: weight, isItalic: isItalic);

        expect(face?.postScriptName, expected == 'italic' ? 'test-italic' : expected);
      });
    }

    test('is looked for again when more have come', () {
      final sut = _book([]);
      expect(sut.find('Test', weight: 400, isItalic: false), isNull);

      sut.add(FontFace.readAll(newFont()));

      expect(sut.find('Test', weight: 400, isItalic: false), isNotNull);
    });
  });

  test('Letters are thickened only when the font has no bold ones', () {
    expect(isFaceThickened(_face(newFont()), weight: 700), isTrue);
    expect(isFaceThickened(_face(newFont()), weight: 500), isFalse);
    expect(isFaceThickened(_face(newFont(isBold: true)), weight: 700), isFalse);
  });

  test('No font is heavier than anything', () => expect(_face(newFont(weight: 65000)).weight, 1000));

  test('Whatever is broken is passed over', () {
    expect(FontFace.readAll(Uint8List(0)), isEmpty);
    expect(FontFace.readAll(Uint8List.fromList('<html>not found</html>'.codeUnits)), isEmpty);

    final random = Random(11);
    for (final whole in [
      newFont(),
      newCollection([newFont(family: 'One'), newFont(family: 'Two')]),
    ]) {
      for (var round = 0; round < 1500; round++) {
        final broken = Uint8List.fromList(round.isEven ? whole.sublist(0, random.nextInt(whole.length)) : whole);
        for (var i = 0; round > 200 && i < 6 && broken.isNotEmpty; i++) {
          broken[random.nextInt(min(broken.length, 400))] = random.nextInt(256);
        }

        for (final face in FontFace.readAll(broken)) {
          face.takeBytes();
        }
      }
    }
  });
}
