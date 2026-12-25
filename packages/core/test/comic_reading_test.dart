import 'package:core/core.dart';
import 'package:test/test.dart';

import 'archives.dart';

final tall = newPicture(1000, 1500);
final wide = newPicture(1600, 900);

/// Three times as high as a screen is, when it fills the width.
final high = newPicture(1600, 2700);

/// Three times as high as a screen is, when it fills half of the width.
final strip = newPicture(800, 2700);

Future<ComicReading> newSut(List<Object> pages, {ComicView view = ComicView.page}) async => ComicReading(
  await openComic({for (final (index, page) in pages.indexed) '$index.png': page}),
  screenRatio: 16 / 9,
  view: view,
);

void main() {
  /// `3+4 at 0.0`.
  String at(ComicReading sut) => '${sut.place.value!.pages.join('+')} at ${sut.place.value!.top.toStringAsFixed(1)}';

  /// Every place from here to the end, or back to the start.
  Future<List<String>> walk(ComicReading sut, {required int direction}) async {
    final places = [at(sut)];
    while (await sut.turn(direction)) {
      places.add(at(sut));
    }
    return places;
  }

  test('shows one page after another, and stops at both ends', () async {
    final sut = await newSut([tall, tall, wide]);
    await sut.open(0);
    expect(sut.isAtEnd, isFalse);

    expect(await walk(sut, direction: 1), ['0 at 0.0', '1 at 0.0', '2 at 0.0']);
    expect(sut.isAtEnd, isTrue);
    expect(await walk(sut, direction: -1), hasLength(3));
  });

  test('shows pages in pairs and goes back over the same pairs', () async {
    final sut = await newSut([tall, tall, tall, wide, tall, tall], view: ComicView.spread);
    await sut.open(0);
    final pairs = ['0 at 0.0', '1+2 at 0.0', '3 at 0.0', '4+5 at 0.0'];

    expect(await walk(sut, direction: 1), pairs);
    expect(sut.isAtEnd, isTrue);
    expect(await walk(sut, direction: -1), pairs.reversed);
  });

  test('goes down a page that fills the width before going on', () async {
    final sut = await newSut([high, wide, high], view: ComicView.width);
    await sut.open(0);

    expect(await walk(sut, direction: 1), [
      '0 at 0.0',
      '0 at 0.4',
      '0 at 0.8',
      '0 at 1.0',
      '1 at 0.0',
      '2 at 0.0',
      '2 at 0.4',
      '2 at 0.8',
      '2 at 1.0',
    ]);
    expect(sut.isAtEnd, isTrue);

    await sut.turn(-1);
    await sut.turn(-1);
    await sut.turn(-1);
    await sut.turn(-1);
    expect(at(sut), '1 at 0.0');
    await sut.turn(-1);
    expect(at(sut), '0 at 1.0');
  });

  for (final view in ComicView.values) {
    test('goes down a long strip at half the width, also when pages are shown by ${view.name}', () async {
      final sut = await newSut([strip, tall, strip], view: view);
      await sut.open(0);
      expect(sut.place.value!.width, 0.5);

      expect(await walk(sut, direction: 1), containsAllInOrder(['0 at 0.0', '0 at 0.4', '0 at 1.0']));
      expect(at(sut), '2 at 1.0');
    });
  }

  for (final (page, pages) in [
    (0, [0]),
    (3, [3, 4]),
    (4, [3, 4]),
    (5, [5, 6]),
    (99, [7]),
  ]) {
    test('finds the pair of page $page', () async {
      final sut = await newSut([for (var i = 0; i < 8; i++) tall], view: ComicView.spread);

      await sut.open(page, isPaired: true);

      expect(sut.place.value!.pages, pages);
    });
  }

  test('stays at the same page when the view changes', () async {
    final sut = await newSut([for (var i = 0; i < 8; i++) tall]);
    await sut.open(4);

    await sut.setView(ComicView.spread);
    expect(sut.place.value!.pages, [3, 4]);
    await sut.setView(ComicView.width);
    expect(at(sut), '3 at 0.0');
  });

  test('fits a page of unknown size on the screen', () async {
    final sut = await newSut([
      [1, 2, 3],
      tall,
    ], view: ComicView.width);
    await sut.open(0);
    expect(sut.place.value!.width, isNull);

    await sut.turn(1);

    expect(at(sut), '1 at 0.0');
  });

  test('forgets a turn when something else was opened meanwhile', () async {
    final sut = await newSut([for (var i = 0; i < 9; i++) tall], view: ComicView.spread);
    await sut.open(1);

    final turn = sut.turn(1);
    await sut.open(7);
    await turn;

    expect(sut.place.value!.pages, [7, 8]);
  });

  group('under a finger', () {
    String? beside(ComicReading sut, int direction) => switch (sut.peek(direction)) {
      null => null,
      final place => '${place.pages.join('+')} at ${place.top.toStringAsFixed(1)}',
    };

    test('knows what is beside a page before anybody turns to it', () async {
      final sut = await newSut([tall, tall, tall, tall, tall], view: ComicView.spread);
      await sut.open(1);
      await pumpEventQueue();

      expect((beside(sut, -1), beside(sut, 1)), ('0 at 0.0', '3+4 at 0.0'));
      await sut.turn(1);
      await pumpEventQueue();
      expect((beside(sut, -1), beside(sut, 1)), ('1+2 at 0.0', null));
      expect((sut.hasMore(-1), sut.hasMore(1)), (true, false));
    });

    test('begins at the end of a long page that comes back', () async {
      final sut = await newSut([high, high, tall], view: ComicView.width);
      await sut.open(1);
      await pumpEventQueue();

      expect((beside(sut, -1), beside(sut, 1)), ('0 at 1.0', '2 at 0.0'));
    });

    test('goes along a long page, and says what is left past its end', () async {
      final sut = await newSut([high, tall], view: ComicView.width);
      await sut.open(0);

      // Three screens high, so there are two below the first.
      expect(sut.slide(0.5), 0);
      expect(at(sut), '0 at 0.3');
      expect(sut.slide(2), closeTo(0.5, 1e-9));
      expect(at(sut), '0 at 1.0');
      expect(sut.slide(-3), closeTo(-1, 1e-9));
      expect(sut.isAtEnd, isFalse);
    });

    test('leaves a page alone of which all is in sight', () async {
      final sut = await newSut([tall]);
      await sut.open(0);

      expect(sut.slide(0.2), 0.2);
      expect(at(sut), '0 at 0.0');
    });

    test('keeps its place when the screen is turned, and shows what fits that', () async {
      final sut = await newSut([tall, tall, high], view: ComicView.width);
      await sut.open(2);
      sut.slide(1);

      await sut.fit(screenRatio: 4 / 3, view: ComicView.width);
      expect(at(sut), '2 at 0.5');

      await sut.fit(screenRatio: 4 / 3, view: ComicView.spread);
      expect(at(sut), '1+2 at 0.0');
    });

    test('lets a strip fill a narrow screen', () async {
      final sut = ComicReading(await openComic({'1.png': strip}), screenRatio: 0.5, stripWidth: 1);
      await sut.open(0);

      expect(sut.place.value!.width, 1);
      expect(sut.slide(10), closeTo(10 - (2700 / 800 * 0.5 - 1), 1e-9));
    });
  });
}
