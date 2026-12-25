import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:client/components/line_mouse.dart';
import 'package:client/components/spinner.dart';
import 'package:client/components/zoom_box.dart';
import 'package:client/constants.dart';
import 'package:client/screens/books/book_picture.dart';
import 'package:client/screens/books/book_screen.dart';
import 'package:client/screens/books/comic_page.dart';
import 'package:client/screens/books/comic_reader.dart';
import 'package:client/screens/books/place_bar.dart';
import 'package:client/screens/books/text_page.dart';
import 'package:client/screens/books/text_reader.dart';
import 'package:client/screens/home_shell.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../../packages/core/test/archives.dart';
import 'harness.dart';
import 'music_server.dart' show MusicSteps, songAnswers;
import 'photos_test.dart' show keepDown;
import 'test_mouse.dart';

Map<String, Object?> newBook(
  String id, {
  String extension = 'epub',
  int ticks = 0,
  Map<String, Object?> extra = const {},
}) => {
  'Id': id,
  'Name': 'Book $id',
  'Type': 'Book',
  'MediaType': 'Book',
  'Path': '/books/$id.$extension',
  'ParentId': 'shelf',
  'RunTimeTicks': textBookTicks,
  'UserData': {'PlaybackPositionTicks': ticks},
  ...extra,
};

/// Cannot be packed any smaller, and keeps two files in a book apart.
final filler = _newFiller();

Uint8List _newFiller() {
  final random = Random(1);
  return Uint8List.fromList([for (var i = 0; i < fileBlockBytes * 2; i++) random.nextInt(256)]);
}

/// Three chapters of numbered sentences, each about three pages long.
Map<String, Object> newStory({String language = 'en', int sentences = 90}) => newNovel(
  extra: {
    'OEBPS/book.opf':
        '<package><metadata><dc:language>$language</dc:language></metadata><manifest>'
        '<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>'
        '${[for (var i = 1; i <= 3; i++) '<item id="c$i" href="c$i.html" media-type="text/html"/>'].join()}'
        '</manifest><spine>${[for (var i = 1; i <= 3; i++) '<itemref idref="c$i"/>'].join()}</spine></package>',
    'OEBPS/nav.xhtml':
        '<nav epub:type="toc"><ol>${[for (var i = 1; i <= 3; i++) '<li><a href="c$i.html">Chapter $i</a></li>'].join()}</ol></nav>',
    for (var i = 1; i <= 3; i++) ...{
      'OEBPS/c$i.html':
          '<html><body><h1>Chapter $i</h1>'
          '${[for (var line = 1; line <= sentences; line++) '<p>Line $i.$line of the story, as it was told.</p>'].join()}'
          '${i == 3 ? '<img src="far.png" alt="The far shore"/>' : ''}</body></html>',
    },
    // Not in one piece with the text, so that it has to be fetched for the last chapter.
    'OEBPS/filler1': filler,
    'OEBPS/far.png': newPicture(600, 400),
    'OEBPS/filler2': filler,
  },
);

/// Opens a book from wherever the app is.
Future<TestContext> openBookOf(
  WidgetTester tester, {
  required Map<String, Object?> item,
  required Object file,
  Map<String, Object?> extra = const {},
  Size? window,
  Size? phone,
  EdgeInsets edges = EdgeInsets.zero,
  double textScale = 1,
}) async {
  final ctx = TestContext(tester, {'GET /Items/${item['Id']}': item, ...extra});
  ctx.server.files['/Items/${item['Id']}/File'] = file is Map<String, Object> ? newZip(file) : file;
  await ctx.start(window: window, phone: phone, edges: edges, textScale: textScale);
  openBook(tester.element(find.byType(HomeShell)), BaseItemDto(item));
  await ctx.settle();
  return ctx;
}

String pageText(WidgetTester tester) => tester.widget<TextPageView>(find.byType(TextPageView)).page.text;

/// The number of the first line on the page, such as `2.14`.
String firstLine(WidgetTester tester) => RegExp(r'Line (\S+)').firstMatch(pageText(tester))!.group(1)!;

/// Everything the server was told about places in books, in order.
List<int> savedPlaces(TestContext ctx, String path) => [
  for (final request in ctx.server.to(path)) (request.body! as Map<String, Object?>)['PositionTicks']! as int,
];

Future<Uint8List> _draw(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawPaint(Paint()..color = const Color(0xFF336699));
  final image = await recorder.endRecording().toImage(width, height);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

/// Opens a comic of upright pages, or of strips that are four times as high as wide.
Future<TestContext> openComicBook(
  WidgetTester tester, {
  int count = 8,
  int page = 0,
  bool isStrip = false,
  int? broken,
  Size? phone,
}) async {
  final picture = (await tester.runAsync(() => isStrip ? _draw(30, 120) : _draw(60, 90)))!;
  final ctx = await openBookOf(
    tester,
    item: newBook('c1', extension: 'cbz', ticks: pageTicks(page), extra: {'SeriesName': 'Cranes'}),
    // Not in one piece, so that each page has to be fetched.
    file: {
      for (var i = 0; i < count; i++) '${i + 1}.png': i == broken ? const [1, 2, 3] : [...picture, ...filler],
    },
    phone: phone,
  );
  await ctx.settlePictures();
  await ctx.settle();
  return ctx;
}

List<int> shownPages(WidgetTester tester) =>
    tester.widget<ComicReader>(find.byType(ComicReader)).reading.place.value!.pages;

void main() {
  for (final (name, extension, file) in [
    ('text', 'epub', newStory()),
    (
      'comic',
      'cbz',
      {
        '1.png': const [1, 2, 3],
      },
    ),
  ]) {
    testWidgets('leaves time to read a page of a $name before the screensaver comes', (tester) async {
      final ctx = await openBookOf(
        tester,
        item: newBook('b1', extension: extension),
        file: file,
      );
      ctx.services.preferences.screensaverMinutes.value = 1;
      await ctx.settle(readingLimit - const Duration(minutes: 1));
      expect(ctx.services.idle.isIdle.value, isFalse);

      await ctx.settle(const Duration(minutes: 2));
      expect(ctx.services.idle.isIdle.value, isTrue);

      await ctx.press([down]);
      await ctx.back();
      await ctx.settle(const Duration(minutes: 2));
      expect(ctx.services.idle.isIdle.value, isTrue);
      await ctx.finish();
    });
  }

  group('text', () {
    testWidgets('opens where it was left, and tells the server about every page', (tester) async {
      final ctx = await openBookOf(
        tester,
        item: newBook('b1', ticks: textTicks(0.5)),
        file: newStory(),
      );
      expect(pageText(tester), contains('Line 2.'));
      final opened = firstLine(tester);

      await ctx.press([right]);
      expect(firstLine(tester), isNot(opened));
      await ctx.press([left]);
      expect(firstLine(tester), opened);

      await ctx.press([right]);
      await ctx.back();
      expect(find.byType(BookScreen), findsNothing);
      final places = savedPlaces(ctx, '/Sessions/Playing/Progress');
      expect(places, hasLength(4));
      expect(places.last, greaterThan(places.first));
      expect(savedPlaces(ctx, '/Sessions/Playing/Stopped'), [places.last]);
      expect(ctx.server.to('/UserPlayedItems/b1'), isEmpty);
      await ctx.finish();
    });

    testWidgets('turns with the channel keys as well', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory());
      final first = firstLine(tester);

      await ctx.press([LogicalKeyboardKey.channelDown]);
      expect(firstLine(tester), isNot(first));
      await ctx.press([LogicalKeyboardKey.channelUp]);
      expect(firstLine(tester), first);
      await ctx.finish();
    });

    testWidgets('leaves the keys of the music to the music', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory());

      expect(await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause), isFalse);
      await ctx.press([select]);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause), isFalse);
      await ctx.finish();
    });

    testWidgets('has no sign of the music over it, and turns with no key of the music while that plays', (
      tester,
    ) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), extra: songAnswers);
      await ctx.playSongs(1);
      await ctx.back();
      final first = firstLine(tester);
      expect(find.text('Song 1'), findsNothing);

      await ctx.press([LogicalKeyboardKey.mediaFastForward]);
      expect(ctx.playing.log.last, startsWith('seek'));
      expect(firstLine(tester), first);
      await ctx.press([LogicalKeyboardKey.mediaStop, LogicalKeyboardKey.mediaFastForward]);

      expect(firstLine(tester), isNot(first));
      await ctx.finish();
    });

    testWidgets('goes on with left in a book read from right to left', (tester) async {
      final ctx = await openBookOf(
        tester,
        item: newBook('b1'),
        file: newStory(language: 'he'),
      );
      final first = firstLine(tester);

      await ctx.press([left]);
      expect(firstLine(tester), isNot(first));
      await ctx.press([right]);
      expect(firstLine(tester), first);

      await ctx.press([down, up]);
      await keepDown(ctx, left, repeats: 30);
      await ctx.press([select]);
      expect(firstLine(tester), isNot(startsWith('1.')));
      await ctx.finish();
    });

    testWidgets('has buttons that Back puts away before it leaves', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory());

      await ctx.press([select]);
      expect(find.text('Contents'), findsOneWidget);
      await ctx.back();
      expect(find.text('Contents'), findsNothing);
      final first = firstLine(tester);
      await ctx.press([right]);
      expect(firstLine(tester), isNot(first));
      await ctx.back();
      expect(find.byType(BookScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('goes to a chapter from the contents, which start at the one that is open', (tester) async {
      final ctx = await openBookOf(
        tester,
        item: newBook('b1', ticks: textTicks(0.5)),
        file: newStory(),
      );

      await ctx.press([down, select, down, select]);

      expect(firstLine(tester), '3.1');
      expect(find.text('Contents'), findsNothing);
      await ctx.press([left]);
      expect(pageText(tester), contains('Line 2.90'));
      await ctx.finish();
    });

    testWidgets('keeps the place when the text gets larger', (tester) async {
      final ctx = await openBookOf(
        tester,
        item: newBook('b1', ticks: textTicks(0.5)),
        file: newStory(),
      );
      final before = pageText(tester);
      final place = firstLine(tester);

      await ctx.press([down, right, select]);
      expect(find.text('Two columns'), findsOneWidget);
      await ctx.press([select, down, down, select]);

      expect(find.text('Two columns'), findsNothing);
      expect(before, contains(pageText(tester).split('\n').first));
      await ctx.back();
      // The remote is still on the button the panel was opened from.
      await ctx.press([select]);
      expect(find.text('Colours'), findsOneWidget);
      await ctx.back();
      await ctx.back();
      await ctx.press([right, left]);
      expect(before, contains(pageText(tester).split('\n').first));
      expect(firstLine(tester).split('.').first, place.split('.').first);
      await ctx.finish();
    });

    testWidgets('lays its pages out again for another zoom level, at the same place', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory());
      await ctx.press([right, right, right, right]);
      final first = firstLine(tester);

      for (final zoom in [80, 125, 100]) {
        ctx.session.preferences.zoom.value = zoom;
        await ctx.settle();

        final page = tester.widget<TextPageView>(find.byType(TextPageView)).page;
        expect(page.look.screen, tester.element(find.byType(TextPageView)).size);
        expect(pageText(tester), contains('Line $first '));
      }
      expect(firstLine(tester), first);
      await ctx.finish();
    });

    testWidgets('lays its first page out for the level chosen while the book was loading', (tester) async {
      final item = Completer<Object?>();
      final ctx = await openBookOf(
        tester,
        item: newBook('b1'),
        file: newStory(),
        extra: {'GET /Items/b1': (ApiRequest _) => item.future},
      );
      expect(find.byType(TextReader), findsNothing);

      ctx.session.preferences.zoom.value = 125;
      await ctx.settle();
      item.complete(newBook('b1'));
      await ctx.settle();

      final page = tester.widget<TextPageView>(find.byType(TextPageView)).page;
      expect(page.look.screen, tester.element(find.byType(TextPageView)).size);
      expect(firstLine(tester), '1.1');
      await ctx.finish();
    });

    testWidgets('goes anywhere with a mouse on that line, once it is let go', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), window: const Size(1280, 800));
      await ctx.press([down]);
      final line = tester.getRect(find.byType(PlaceBar));
      final mouse = TestMouse(ctx);
      final words = find.byType(LineLabel);

      final hand = await mouse.hold(line.centerLeft + const Offset(100, 0));
      expect(words, findsOneWidget);
      final first = tester.widget<LineLabel>(words).text;
      await hand.moveTo(line.centerLeft + Offset(line.width * 0.8, 0));
      expect(tester.widget<LineLabel>(words).text, isNot(first));
      expect(firstLine(tester), '1.1');
      await hand.release();

      expect(find.byType(PlaceBar), findsNothing);
      expect(firstLine(tester), isNot(startsWith('1.')));
      await ctx.finish();
    });

    testWidgets('stays on its page when the hand on that line presses Escape', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), window: const Size(1280, 800));
      // With the highlight on the line, which then has words of its own.
      await ctx.press([down, up]);
      final hand = await TestMouse(ctx).hold(tester.getCenter(find.byType(PlaceBar)));
      expect(find.byType(LineLabel), findsOneWidget);

      await ctx.press([LogicalKeyboardKey.escape]);
      await hand.release();

      expect(find.byType(PlaceBar), findsOneWidget);
      expect(firstLine(tester), '1.1');
      await ctx.finish();
    });

    testWidgets('goes anywhere with a finger on that line, also right after keys', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), phone: const Size(1180, 820));
      await ctx.press([down, up]);
      final line = tester.getRect(find.byType(PlaceBar));
      expect(tester.widget<PlaceBar>(find.byType(PlaceBar)).focusNode.hasFocus, isTrue);

      await tester.tapAt(line.centerLeft + Offset(line.width * 0.8, 0));
      await ctx.settle();

      expect(find.byType(PlaceBar), findsNothing);
      expect(firstLine(tester), isNot(startsWith('1.')));
      await ctx.finish();
    });

    testWidgets('can go away while a hand holds that line', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), window: const Size(1280, 800));
      await ctx.press([down]);
      final hand = await TestMouse(ctx).hold(tester.getCenter(find.byType(PlaceBar)));

      Navigator.of(tester.element(find.byType(PlaceBar))).popUntil((route) => route.isFirst);
      await ctx.settle();
      await hand.release();

      expect(tester.takeException(), isNull);
      await ctx.finish();
    });

    testWidgets('goes anywhere with the line above the buttons', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory());

      await ctx.press([down, up]);
      await keepDown(ctx, right, repeats: 30);
      await ctx.settle();
      expect(find.descendant(of: find.byType(PlaceBar), matching: find.textContaining('Chapter')), findsOneWidget);
      expect(firstLine(tester), '1.1');
      await ctx.press([select]);

      expect(find.byType(PlaceBar), findsNothing);
      expect(firstLine(tester), isNot(startsWith('1.')));
      await ctx.finish();
    });

    testWidgets('is finished at its end, and offers what comes next', (tester) async {
      final volumes = [
        for (final id in ['b1', 'b2']) newBook(id, extra: {'SeriesName': 'Roads'}),
      ];
      final ctx = await openBookOf(
        tester,
        item: {
          ...volumes.first,
          'UserData': {'PlaybackPositionTicks': textTicks(0.999)},
        },
        file: newStory(),
        extra: {
          'GET /Items': newPage(volumes),
          'GET /Items/b2': volumes.last,
          'POST /UserPlayedItems/b1': <String, Object?>{},
        },
      );
      ctx.server.files['/Items/b2/File'] = newZip(newStory());

      await ctx.press([right]);
      expect(find.text('You have reached the end'), findsOneWidget);
      await ctx.press([select]);

      expect(tester.widget<TextReader>(find.byType(TextReader)).item.id, 'b2');
      expect(firstLine(tester), '1.1');
      expect(ctx.server.to('/UserPlayedItems/b1'), hasLength(1));
      await ctx.back();
      expect(ctx.server.to('/UserPlayedItems/b2'), isEmpty);
      await ctx.finish();
    });

    testWidgets('is not finished by just looking at its end', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory());

      await ctx.press([down, up]);
      await keepDown(ctx, right, repeats: 60);
      await ctx.press([select]);
      expect(find.text('100%'), findsOneWidget);
      await ctx.back();

      expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
      expect(ctx.server.to('/UserPlayedItems/b1'), isEmpty);
      await ctx.finish();
    });

    testWidgets('only offers to close a book without another after it', (tester) async {
      final ctx = await openBookOf(
        tester,
        item: newBook('b1', ticks: textTicks(0.999)),
        file: newStory(),
      );

      await ctx.press([right]);
      expect(find.text('You have reached the end'), findsOneWidget);
      expect(find.textContaining('Read next'), findsNothing);
      await ctx.press([select]);

      expect(find.byType(BookScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('stays on the page when the next one cannot be fetched, and goes on later', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory());
      final file = ctx.server.files['/Items/b1/File']!;
      ctx.server.files['/Items/b1/File'] = const ServerUnreachable('');

      await ctx.press([down, select, down, down, select]);
      expect(find.textContaining('This page could not be loaded'), findsOneWidget);
      expect(firstLine(tester), '1.1');

      ctx.server.files['/Items/b1/File'] = file;
      await ctx.press([down, select, down, down, select]);
      expect(firstLine(tester), '3.1');
      await ctx.finish();
    });
  });

  group('opening', () {
    for (final (name, extension, file, message) in [
      ('damaged', 'epub', Uint8List.fromList('not a book'.codeUnits), 'This book is damaged'),
      ('of an unknown kind', 'pdf', Uint8List.fromList('%PDF'.codeUnits), 'EPUB books can, and CBZ comics'),
      ('locked by its shop', 'epub', newZip(newStory(), isLocked: true), 'locked by the shop'),
    ]) {
      testWidgets('says what is wrong with a book that is $name', (tester) async {
        final ctx = await openBookOf(
          tester,
          item: newBook('b1', extension: extension),
          file: file,
        );

        expect(find.textContaining(message), findsOneWidget);
        await ctx.press([select]);
        expect(find.byType(BookScreen), findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('can be tried again when the server is away', (tester) async {
      final ctx = await openBookOf(tester, item: newBook('b1'), file: const ServerUnreachable(''));
      expect(find.byType(TextReader), findsNothing);

      ctx.server.files['/Items/b1/File'] = newZip(newStory());
      await ctx.press([select]);

      expect(firstLine(tester), '1.1');
      await ctx.finish();
    });
  });

  group('comic', () {
    const openPages = openComicBook;

    const shown = shownPages;

    testWidgets('opens at its page, and tells the server about every other', (tester) async {
      final ctx = await openPages(tester, page: 3);
      expect(shown(tester), [3]);
      expect(find.byType(Image), findsOneWidget);

      await ctx.press([right, right, left]);
      expect(shown(tester), [4]);
      await ctx.back();

      expect(savedPlaces(ctx, '/Sessions/Playing/Progress').map((ticks) => ticks ~/ ticksPerPage), [3, 4, 5, 4]);
      expect(savedPlaces(ctx, '/Sessions/Playing/Stopped'), [pageTicks(4)]);
      await ctx.finish();
    });

    testWidgets('has the pages beside this one ready again for someone who is back in the app', (tester) async {
      final ctx = await openPages(tester, page: 3);
      await ctx.settlePictures();
      final page = tester.widget<Image>(find.byType(Image)).image as BookPicture;
      final cache = PaintingBinding.instance.imageCache;
      final beside = [
        for (final name in [2, 4]) BookPicture(book: page.book, name: name, read: page.read, box: page.box),
      ];
      expect(beside.every(cache.containsKey), isTrue);

      hideApp(tester);
      expect(beside.any(cache.containsKey), isFalse);
      showApp(tester);
      await ctx.settlePictures();

      expect(beside.every(cache.containsKey), isTrue);
      await ctx.finish();
    });

    testWidgets('shows two pages after the cover, and remembers the way it is read', (tester) async {
      final ctx = await openPages(tester);
      await ctx.press([down, select, select, down, select]);
      await ctx.press([down, select, down, select]);
      await ctx.back();
      await ctx.back();

      // From right to left now.
      await ctx.press([left]);

      expect(shown(tester), [1, 2]);
      final spread = tester.widget<ComicSpread>(find.byType(ComicSpread));
      expect(spread.direction, TextDirection.rtl);
      final stored = ctx.session.books.preferences.directionOf(
        BaseItemDto({'Id': 'c2', 'SeriesName': 'Cranes'}),
        initial: ReadingDirection.leftToRight,
      );
      expect(stored.value, ReadingDirection.rightToLeft);
      await ctx.finish();
    });

    testWidgets('shows only numbers while the key is held', (tester) async {
      final ctx = await openPages(tester, count: 60);

      await tester.sendKeyDownEvent(right);
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyRepeatEvent(right);
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(ComicSpread), findsNothing);
      expect(find.textContaining('of 60'), findsOneWidget);
      await tester.sendKeyUpEvent(right);
      await ctx.settle();
      await ctx.settlePictures();

      expect(shown(tester).single, greaterThan(12));
      expect(find.byType(ComicSpread), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('comes closer while select is held, and Back shows all of it before leaving', (tester) async {
      final ctx = await openPages(tester);
      PictureZoom? zoom() => tester.widget<ZoomBox>(find.byType(ZoomBox)).zoom;

      await ctx.hold(select);
      expect(zoom()?.isClose, isTrue);
      final start = zoom()!;
      await ctx.press([down]);
      expect(zoom()!.y, isNot(start.y));
      expect(shown(tester), [0]);

      await ctx.back();
      expect(zoom()?.isClose, isFalse);
      await ctx.press([right]);
      expect(shown(tester), [1]);
      await ctx.back();
      expect(find.byType(BookScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('goes down a long strip before the next page', (tester) async {
      final ctx = await openPages(tester, count: 2, isStrip: true);
      double top() => tester.widget<ComicStrip>(find.byType(ComicStrip)).top;
      expect(top(), 0);

      await ctx.press([down]);
      expect(top(), greaterThan(0));
      await ctx.press([up]);
      expect(top(), 0);
      await ctx.press([down, down, down, down]);
      expect((shown(tester).single, top()), (0, 1.0));
      await ctx.press([down]);

      expect((shown(tester).single, top()), (1, 0.0));
      await ctx.press([up]);
      expect((shown(tester).single, top()), (0, 1.0));
      await ctx.finish();
    });

    testWidgets('reads on past a page that is broken', (tester) async {
      final ctx = await openPages(tester, broken: 1);

      await ctx.press([right]);
      await ctx.settlePictures();
      expect(find.text('This page cannot be shown'), findsOneWidget);
      await ctx.press([right]);

      expect(shown(tester), [2]);
      await ctx.finish();
    });

    testWidgets('loads a page again that there was no room for', (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final room = cache.maximumSizeBytes;
      addTearDown(() => cache.maximumSizeBytes = room);
      final ctx = await openPages(tester);
      cache.maximumSizeBytes = 1;
      await ctx.press([right]);
      await ctx.settlePictures();
      // The next one has come as well by then.
      await ctx.settlePictures();
      expect(find.byType(Image), findsOneWidget);

      await ctx.press([right]);
      expect(shown(tester), [2]);
      expect(find.byType(Spinner), findsOneWidget);
      await ctx.settlePictures();

      expect(find.byType(Image), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('loads nothing again on the way down a page', (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final room = cache.maximumSizeBytes;
      addTearDown(() => cache.maximumSizeBytes = room);
      // As large as strips are on a TV: only two of them fit.
      const pageBytes = 30 * 120 * 4;
      cache.maximumSizeBytes = pageBytes * 2;
      final ctx = await openPages(tester, count: 3, page: 1, isStrip: true);
      await ctx.settlePictures();
      expect((cache.pendingImageCount, cache.currentSizeBytes), (0, pageBytes * 2));

      await ctx.press([down]);

      expect(tester.widget<ComicStrip>(find.byType(ComicStrip)).top, greaterThan(0));
      expect(cache.pendingImageCount, 0);
      await ctx.finish();
    });

    testWidgets('loads a page by itself once the server is back', (tester) async {
      final ctx = await openPages(tester);
      final file = ctx.server.files['/Items/c1/File']!;
      ctx.server.files['/Items/c1/File'] = const ServerUnreachable('');
      await ctx.press([right, right]);
      await ctx.settlePictures();
      await ctx.settle();
      expect(find.byType(Image), findsNothing);

      ctx.server.files['/Items/c1/File'] = file;
      await ctx.settle(const Duration(seconds: 6));
      await ctx.settlePictures();
      await ctx.settle();

      expect(shown(tester), [2]);
      expect(find.byType(Image), findsOneWidget);
      await ctx.finish();
    });
  });
}
