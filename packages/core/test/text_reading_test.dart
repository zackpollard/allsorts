import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'archives.dart';
import 'fakes.dart';

class FakePage implements TextPage {
  const FakePage(this.start, this.end);

  @override
  final int start;
  @override
  final int end;
}

/// Puts [size] characters on each page.
PageMaker<FakePage> newMaker(int size, {List<int>? made}) => (blocks, {required isRightToLeft}) async {
  final start = blocks.firstOrNull?.start ?? 0;
  final end = blocks.lastOrNull?.end ?? 0;
  made?.add(start);
  return [for (var at = start; at < end; at += size) FakePage(at, min(end, at + size))];
};

void main() {
  late List<int> made;

  Future<TextReading<FakePage>> newSut(List<int> lengths, {int size = 100}) async {
    made = [];
    return TextReading(await openEpub(newBookOf(lengths)), make: newMaker(size, made: made));
  }

  (int, int) at(TextReading<FakePage> sut) => (sut.place.chapter, sut.page.value!.start);

  test('goes through all pages and stops at both ends', () async {
    final sut = await newSut([250, 0, 100]);
    await sut.open((chapter: 0, offset: 0));

    expect(await sut.turn(-1), isFalse);
    final seen = [at(sut)];
    while (await sut.turn(1)) {
      expect(sut.isAtEnd, at(sut) == (2, 0));
      seen.add(at(sut));
    }
    expect(seen, [(0, 0), (0, 100), (0, 200), (2, 0)]);

    while (await sut.turn(-1)) {
      seen.add(at(sut));
    }
    expect(seen.skip(4), [(0, 200), (0, 100), (0, 0)]);
  });

  test('knows the pages beside the one shown, across chapters as well', () async {
    final sut = await newSut([250, 0, 100]);
    (int, int)? beside(int direction) => switch (sut.peek(direction)) {
      null => null,
      (:final page, :final place) => (place.chapter, page.start),
    };
    await sut.open((chapter: 0, offset: 0));
    await pumpEventQueue();

    expect((beside(-1), beside(1)), (null, (0, 100)));
    expect((sut.hasMore(-1), sut.hasMore(1)), (false, true));

    await sut.turn(1);
    await sut.turn(1);
    await pumpEventQueue();
    expect((beside(-1), beside(1)), ((0, 100), (2, 0)));
    expect(at(sut), (0, 200), reason: 'nothing turns by looking');

    await sut.turn(1);
    await pumpEventQueue();
    expect((beside(-1), beside(1)), ((0, 200), null));
    expect((sut.hasMore(-1), sut.hasMore(1)), (true, false));
  });

  test('opens the page a place is on, and keeps that place itself', () async {
    final sut = await newSut([1000, 1000]);

    await sut.open((chapter: 1, offset: 555));

    expect(at(sut), (1, 500));
    expect(sut.place, (chapter: 1, offset: 555));
    expect(sut.progress, sut.book.progressAt((chapter: 1, offset: 555)));
  });

  test('opens the nearest text when there is none at a place', () async {
    final sut = await newSut([0, 0, 300, 0]);

    await sut.open((chapter: 0, offset: 0));
    expect(at(sut), (2, 0));

    await sut.open((chapter: 3, offset: 0));
    expect(at(sut), (2, 0));
    await sut.turn(1);
    await sut.turn(1);
    expect(sut.isAtEnd, isTrue);
  });

  test('says that a book without a word is damaged', () async {
    final sut = await newSut([0, 0]);

    await expectLater(sut.open((chapter: 0, offset: 0)), throwsProblem(BookProblem.damaged));
  });

  test('stays at the same words when the size of the text changes', () async {
    final sut = await newSut([5000]);
    await sut.open((chapter: 0, offset: 1234));

    for (final (size, start) in [(1000, 1000), (70, 1190), (100, 1200)]) {
      await sut.remake(newMaker(size));
      expect(at(sut), (0, start));
    }
  });

  test('lays out a long chapter in parts, with the next one ready in time', () async {
    // Paragraphs are cut at 4000 characters, and parts begin after 40,000.
    final sut = await newSut([100000], size: 4000);
    await sut.open((chapter: 0, offset: 0));
    await pumpEventQueue();
    expect(made, [0]);

    while (sut.page.value!.start < 36000) {
      await sut.turn(1);
    }
    await pumpEventQueue();
    expect(made, hasLength(2));

    final starts = <int>[];
    while (await sut.turn(1)) {
      starts.add(sut.page.value!.start);
    }
    expect(starts, isNot(contains(0)));
    expect(sut.page.value!.end, 100000);
    expect(sut.isAtEnd, isTrue);
  });

  test('names the heading each page belongs to, also one in the middle of it', () async {
    final sut = TextReading(await openEpub(newNovel()), make: newMaker(8));

    await sut.open((chapter: 0, offset: 0));
    expect(sut.heading?.label, 'One');
    await sut.turn(1);
    expect(sut.heading?.label, 'Middle');
    await sut.openEntry(sut.book.contents.last);
    expect((at(sut), sut.heading?.label), ((1, 0), 'Two'));
    await sut.openEntry(sut.book.contents[1]);
    expect((sut.place.offset, sut.heading?.label), (12, 'Middle'));
  });

  test('lays out the lines of a book by its language, and by what a chapter says of itself', () async {
    Future<bool> direction(String chapter) async {
      late bool isTextRightToLeft;
      final sut = TextReading<FakePage>(
        await openEpub(
          newNovel(
            extra: {
              'OEBPS/book.opf':
                  '<package><metadata><language>ja</language></metadata>'
                  '<manifest><item id="one" href="text/one.xhtml" media-type="text/html"/></manifest>'
                  '<spine page-progression-direction="rtl"><itemref idref="one"/></spine></package>',
              'OEBPS/text/one.xhtml': chapter,
            },
          ),
        ),
        make: (blocks, {required isRightToLeft}) async {
          isTextRightToLeft = isRightToLeft;
          return const [FakePage(0, 1)];
        },
      );
      await sut.open((chapter: 0, offset: 0));
      return isTextRightToLeft;
    }

    expect(await direction('<html><body>x</body></html>'), isFalse);
    expect(await direction('<html dir="rtl"><body>x</body></html>'), isTrue);
  });

  test('takes one press at a time while a page is on its way', () async {
    final sut = await newSut([100, 100, 100]);
    await sut.open((chapter: 0, offset: 0));

    final turns = [sut.turn(1), sut.turn(1), sut.turn(1)];

    expect(await Future.wait(turns), [true, true, true]);
    expect(at(sut), (1, 0));
  });

  test('is at its end also when what follows cannot be shown', () async {
    final make = newMaker(100);
    final sut = TextReading<FakePage>(
      await openEpub(newBookOf([300, 100, 1])),
      make: (blocks, {required isRightToLeft}) async =>
          blocks.last.end == 1 ? const [] : make(blocks, isRightToLeft: isRightToLeft),
    );
    await sut.open((chapter: 1, offset: 0));
    await pumpEventQueue();
    expect(sut.isAtEnd, isTrue);

    await sut.open((chapter: 0, offset: 200));
    await pumpEventQueue();
    expect(sut.isAtEnd, isFalse);
  });

  test('forgets a line of the contents when something else was opened meanwhile', () async {
    final sut = TextReading(await openEpub(newNovel()), make: newMaker(100));
    await sut.open((chapter: 0, offset: 0));

    final late = sut.openEntry(sut.book.contents.last);
    await sut.open((chapter: 0, offset: 0));
    await late;

    expect(at(sut), (0, 0));
  });

  test('forgets a turn when something else was opened meanwhile', () async {
    final sut = await newSut([100, 100, 100]);
    await sut.open((chapter: 2, offset: 0));

    final turn = sut.turn(-1);
    await sut.open((chapter: 0, offset: 0));
    await turn;

    expect(at(sut), (0, 0));
    await sut.turn(1);
    expect(at(sut), (1, 0));
  });

  test('says when the next page cannot be fetched, and gets it once it can', () async {
    var isAway = false;
    final make = newMaker(100);
    final sut = TextReading<FakePage>(
      await openEpub(newBookOf([300, 100])),
      make: (blocks, {required isRightToLeft}) =>
          isAway ? Future.error(const ServerUnreachable('')) : make(blocks, isRightToLeft: isRightToLeft),
    );
    await sut.open((chapter: 0, offset: 0));
    isAway = true;
    await sut.turn(1);
    await sut.turn(1);

    await expectLater(sut.turn(1), throwsA(isA<ServerUnreachable>()));
    expect(at(sut), (0, 200));

    isAway = false;
    await sut.turn(1);
    expect(at(sut), (1, 0));
  });
}
