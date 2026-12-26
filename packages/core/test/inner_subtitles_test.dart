import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'pgs_file.dart';
import 'styled_file.dart';

Duration _at(num seconds) => Duration(milliseconds: (seconds * 1000).round());

InnerCue _words(num start, num? end, String text) =>
    InnerCue(start: _at(start), end: end == null ? null : _at(end), text: text);

/// What Matroska has of a line.
InnerCue _line(int order, num start, num end, String text, {String style = 'Default'}) =>
    _words(start, end, '$order,0,$style,,0,0,0,,$text');

/// What Matroska has of what [write] writes: all of it without the clocks.
InnerCue newPicture(num start, void Function(PgsFile file) write) {
  final file = PgsFile();
  write(file);
  final bytes = file.take();
  final parts = BytesBuilder();
  for (var at = 0; at < bytes.length;) {
    final end = at + 13 + ByteData.sublistView(bytes).getUint16(at + 11);
    parts.add(Uint8List.sublistView(bytes, at + 10, end));
    at = end;
  }
  return InnerCue(start: _at(start), picture: parts.takeBytes());
}

/// A block that is as far from the left as [left] says, or nothing.
InnerCue _block(num start, {int? left}) => newPicture(start, (file) {
  if (left == null) {
    file
      ..compose(start, const [])
      ..end();
  } else {
    file
      ..compose(start, [newPlace(0, left: left)])
      ..colors({1: discWhite})
      ..picture(0, width: 2, height: 1, packed: const [1, 1, 0, 0])
      ..end();
  }
});

void main() {
  group('findInner', () {
    MediaStream newStream(int index, String codec, {String? language, bool isExternal = false}) => MediaStream({
      'Type': 'Subtitle',
      'Index': index,
      'Codec': codec,
      'Language': language,
      'IsExternal': isExternal,
      'IsTextSubtitleStream': !const ['PGSSUB', 'DVDSUB'].contains(codec),
    });
    const text = (kind: SubtitleKind.text, language: null);
    const styled = (kind: SubtitleKind.styled, language: null);
    const pictures = (kind: SubtitleKind.pictures, language: null);
    const unknown = (kind: null, language: null);
    InnerTrack inLanguage(String language) => (kind: SubtitleKind.text, language: language);

    for (final (name, streams, listed, index, place) in [
      ('by its order', [newStream(2, 'subrip'), newStream(3, 'PGSSUB')], [text, pictures], 3, 1),
      (
        'as the later one of two that are alike',
        [newStream(2, 'subrip', language: 'eng'), newStream(3, 'subrip', language: 'eng')],
        [inLanguage('en'), inLanguage('en')],
        3,
        1,
      ),
      (
        'without counting files beside the video, which have the first numbers',
        [newStream(0, 'subrip', isExternal: true), newStream(3, 'subrip')],
        [text],
        3,
        0,
      ),
      (
        'not when it is such a file',
        [newStream(0, 'subrip', isExternal: true), newStream(3, 'subrip')],
        [text],
        0,
        null,
      ),
      ('beside some that nobody can hand out', [newStream(2, 'DVDSUB'), newStream(3, 'ass')], [unknown, styled], 3, 1),
      ('where the player leaves those out', [newStream(2, 'DVDSUB'), newStream(3, 'ass')], [styled], 3, 0),
      (
        'beside pictures that the player has no words for',
        [newStream(2, 'PGSSUB'), newStream(3, 'ass')],
        [unknown, styled],
        3,
        1,
      ),
      ('not when it is one of those', [newStream(2, 'DVDSUB'), newStream(3, 'ass')], [unknown, styled], 2, null),
      ('not when the player finds more', [newStream(2, 'subrip')], [text, text], 2, null),
      ('not when the player finds none', [newStream(2, 'subrip')], <InnerTrack>[], 2, null),
      ('not when another kind is in its place', [newStream(2, 'subrip')], [pictures], 2, null),
      ('by any name of its language', [newStream(2, 'subrip', language: 'ger')], [inLanguage('de')], 2, 0),
      (
        'not when the languages are in another order',
        [newStream(2, 'subrip', language: 'ger'), newStream(3, 'subrip', language: 'eng')],
        [inLanguage('en'), inLanguage('de')],
        3,
        null,
      ),
    ]) {
      test('finds one $name', () {
        final source = MediaSourceInfo({
          'MediaStreams': [for (final stream in streams) stream.json],
        });

        expect(findInner(listed, source, index), place);
      });
    }
  });

  group('words', () {
    String at(Subtitles sut, num seconds) => sut.at(_at(seconds)).main.text;

    test('come in any order, and the same ones only once', () {
      final sut = InnerWords(isStyled: false)
        ..addAll([_words(20, 22, 'Later')])
        ..addAll([_words(10, 12, 'First'), _words(20, 22, 'Later')]);

      expect([at(sut, 11), at(sut, 15), at(sut, 21)], ['First', '', 'Later']);
      expect(sut.changeAfter(_at(11)), _at(12));
    });

    test('stay until the next ones where nobody says for how long', () {
      final sut = InnerWords(isStyled: false)..addAll([_words(10, null, 'Long')]);
      expect([at(sut, 17), at(sut, 19)], ['Long', ''], reason: 'nothing has come after it yet');

      sut.addAll([_words(30, null, ''), _words(31, null, 'Next')]);

      expect([at(sut, 29), at(sut, 30), at(sut, 32)], ['Long', '', 'Next']);
    });

    test('do not stay until those of another place', () {
      final sut = InnerWords(isStyled: false)
        ..addAll([_words(10, null, 'Before')])
        ..addAll([InnerJump(_at(900)), _words(905, null, 'After')]);

      expect([at(sut, 12), at(sut, 600), at(sut, 906)], ['Before', '', 'After']);
    });

    test('are what is left of a styled line', () {
      final sut = InnerWords(isStyled: true)
        ..addAll([_line(3, 10, 12, r'Well, {\i1}yes'), _words(20, 22, 'no line at all')]);

      expect(at(sut, 11), 'Well, yes');
      expect(at(sut, 21), '');
    });
  });

  group('pictures', () {
    int? at(InnerPictures sut, num seconds) => sut.at(_at(seconds))?.pictures.firstOrNull?.left;

    test('are there from their moment until the next one', () {
      final sut = InnerPictures()..addAll([_block(10, left: 1), _block(12), _block(20, left: 2)], moment: _at(10));

      expect([at(sut, 9), at(sut, 11), at(sut, 13), at(sut, 21)], [null, 1, null, 2]);
      expect(sut.changeAfter(_at(11)), _at(12));
    });

    test('need nothing that came before, unless they say so', () {
      InnerCue again(num start) => newPicture(start, (file) {
        file
          ..compose(start, [newPlace(0, left: 7)], isEntry: false)
          ..end();
      });
      final sut = InnerPictures()..addAll([_block(10, left: 1), again(11)], moment: _at(10));
      expect(at(sut, 11), 7);

      sut.addAll([InnerJump(_at(100)), again(101)], moment: _at(100));
      expect(at(sut, 101), isNull, reason: 'the picture it speaks of was never read');
    });

    test('do not stay for a place that nobody has read yet', () {
      final sut = InnerPictures()..addAll([_block(10, left: 1), _block(12), _block(20, left: 2)], moment: _at(10));

      sut.addAll([InnerJump(_at(40))], moment: _at(40));

      expect([at(sut, 11), at(sut, 40)], [1, null]);
    });

    test('stay known after a jump back, and are replaced as they come again', () {
      final sut = InnerPictures()..addAll([_block(10, left: 1), _block(30), _block(40, left: 2)], moment: _at(10));

      sut.addAll([InnerJump(_at(20))], moment: _at(20));
      expect(at(sut, 20), 1, reason: 'it was known to be there until 30');
      sut.addAll([_block(30), _block(40, left: 2)], moment: _at(20));

      expect([at(sut, 20), at(sut, 31), at(sut, 41)], [1, null, 2]);
    });

    test('are forgotten long after they were shown, but for the one that is still there', () {
      final sut = InnerPictures()..addAll([_block(10, left: 1), _block(12), _block(20, left: 2)], moment: _at(10));

      sut.addAll([_block(200, left: 3)], moment: _at(100));

      expect([at(sut, 11), at(sut, 100), at(sut, 200)], [null, 2, 3]);
    });

    test('that are broken cost nothing but themselves', () {
      final whole = _block(10, left: 1).picture!;
      final sut = InnerPictures()
        ..addAll([
          InnerCue(start: _at(10), picture: Uint8List.sublistView(whole, 0, whole.length - 5)),
          InnerCue(start: _at(15), picture: Uint8List(2)),
          _block(20, left: 2),
        ], moment: _at(10));

      expect([at(sut, 11), at(sut, 21)], [null, 2]);
    });
  });

  group('styled lines', () {
    final header = String.fromCharCodes(newStyled(const [], styles: ['Style: Default,First,40', 'Style: B,Second,40']));

    test('come into their file by time and place, once each', () {
      final file = StyledFile.read(Uint8List.fromList(header.codeUnits))
        ..add([_line(5, 20, 22, 'Later, much later'), _line(2, 10, 12, 'Two'), _line(1, 10, 12, 'One')])
        ..add([_line(5, 20, 22, 'Later, much later'), _line(0, 5, 6, r'{\pos(1,2)}Sign', style: 'B')]);

      expect(file.events.map((event) => event.text), [r'{\pos(1,2)}Sign', 'One', 'Two', 'Later, much later']);
      expect((file.events.first.isPlaced, file.events.first.start, file.events.first.end), (true, 5000, 6000));
      expect(file.families, {'first', 'second'});
      expect(file.shuffles, 1);
    });

    test('leave out what says nothing', () {
      final file = StyledFile.read(Uint8List.fromList(header.codeUnits))
        ..add([InnerJump(_at(5)), _line(1, 10, 10, 'Never'), _line(2, 10, 12, ''), _words(10, 12, 'broken')]);

      expect(file.events, isEmpty);
    });

    test('that lie far away go when there are too many', () {
      final file = StyledFile.read(Uint8List.fromList(header.codeUnits));
      final long = 'a' * (innerStyledLetters ~/ 2);

      file
        ..add([_line(1, 10, 12, 'Gone')])
        ..add([_line(2, 1000, 1002, 'Near')])
        ..add([_line(3, 1100, 1102, long), _line(4, 1101, 1102, '$long.')]);

      expect(file.events.map((event) => event.order), [2, 3, 4]);
      file.add([_line(1, 10, 12, 'Back')]);
      expect(file.events.map((event) => event.order), [1], reason: 'someone went back there');
    });

    test('that come in between are seen by whoever goes through them in order', () {
      final file = StyledFile.read(Uint8List.fromList(header.codeUnits));
      final stage = StyledStage(file, fonts: FontBook(), measure: (letters) => 0);
      file.add([_line(5, 20, 30, '')]);
      expect(stage.changeAfter(0), isNull);

      file.add([_line(5, 20, 30, 'Late')]);

      expect(stage.changeAfter(0), 20000);
    });
  });
}
