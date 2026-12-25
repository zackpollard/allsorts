import 'package:client/components/way_back.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/books/book_picture.dart';
import 'package:client/screens/books/book_screen.dart';
import 'package:client/screens/books/comic_page.dart';
import 'package:client/screens/books/place_bar.dart';
import 'package:client/screens/books/text_page.dart';
import 'package:client/screens/books/text_reader.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/core/test/archives.dart';
import 'books_test.dart' show firstLine, newBook, newStory, openBookOf, openComicBook, pageText, shownPages;
import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);
const _middle = Offset(195, 422);

void main() {
  Future<void> swipe(TestContext ctx, {required bool toLeft, double length = 200}) async {
    final by = Offset(toLeft ? -length : length, 0);
    await ctx.fingers.pull(_middle - by / 2, _middle + by / 2);
    await ctx.settle();
    await ctx.settlePictures();
  }

  Future<void> tap(TestContext ctx, Offset place) async {
    await ctx.fingers.tap(place);
    await ctx.settle();
  }

  group('a book in the hand', () {
    Future<TestContext> open(
      WidgetTester tester, {
      double progress = 0.5,
      Size phone = _phone,
      EdgeInsets edges = _edges,
      double textScale = 1,
      Map<String, Object>? story,
    }) => openBookOf(
      tester,
      item: newBook('b1', ticks: textTicks(progress)),
      file: story ?? newStory(),
      phone: phone,
      edges: edges,
      textScale: textScale,
    );

    TextPageView page(WidgetTester tester) => tester.widget(find.byType(TextPageView));

    testWidgets('is one column of text, clear of what the system has', (tester) async {
      final ctx = await open(tester);

      final look = page(tester).page.look;
      expect(look.columns, 1);
      expect(look.fontSize, closeTo(18.5, 0.01));
      expect(look.pageArea.top, greaterThanOrEqualTo(47));
      expect(look.pageArea.bottom, lessThan(844 - 34));
      expect(tester.getRect(find.text(page(tester).progress)).bottom, lessThanOrEqualTo(844 - 34));
      expect(find.byType(BackArrow), findsNothing);
      expect(ctx.platform.screenCare!.hasBars, isFalse);
      await ctx.finish();
    });

    testWidgets('has its text as large as the phone wants it', (tester) async {
      final ctx = await open(tester, textScale: 2);
      final usual = page(tester).page.look.fontSize;
      expect(usual, greaterThan(18.5 * 1.3));

      ctx.session.books.preferences.textSize.value = TextSize.small;
      await ctx.settle();
      expect(page(tester).page.look.fontSize, lessThan(usual));
      await ctx.finish();
    });

    testWidgets('goes along with a pull, with the next page at its side', (tester) async {
      final ctx = await open(tester);
      final first = firstLine(tester);

      await ctx.fingers.pull(
        const Offset(300, 422),
        const Offset(120, 422),
        meanwhile: () async => expect(find.byType(TextPageView), findsNWidgets(2)),
      );
      await ctx.settle();
      expect(find.byType(TextPageView), findsOneWidget);
      expect(firstLine(tester), isNot(first));

      await swipe(ctx, toLeft: false);
      expect(firstLine(tester), first);
      await swipe(ctx, toLeft: false, length: 60);
      expect(firstLine(tester), first);
      await ctx.finish();
    });

    testWidgets('is read from one end to the other with quick throws', (tester) async {
      final ctx = await open(tester, progress: 0, story: newStory(sentences: 30));
      final seen = {pageText(tester)};

      for (var i = 0; i < 40 && find.text(t('book_end')).evaluate().isEmpty; i++) {
        await ctx.fingers.throwAcross(const Offset(300, 422), const Offset(180, 422));
        await ctx.settle();
        seen.add(pageText(tester));
      }

      expect(find.text(t('book_end')), findsOneWidget);
      for (final chapter in [1, 2, 3]) {
        for (final line in [1, 15, 30]) {
          expect(seen.any((page) => page.contains('Line $chapter.$line of')), isTrue, reason: '$chapter.$line');
        }
      }
      await ctx.finish();
    });

    testWidgets('stays at its start', (tester) async {
      final ctx = await open(tester, progress: 0);
      final first = pageText(tester);

      await swipe(ctx, toLeft: false);

      expect(pageText(tester), first);
      expect(tester.getTopLeft(find.byType(TextPageView)).dx, 0);
      await ctx.finish();
    });

    testWidgets('turns by its outer thirds, and shows its line and buttons in the middle', (tester) async {
      final ctx = await open(tester);
      final first = firstLine(tester);
      await tap(ctx, const Offset(350, 422));
      expect(firstLine(tester), isNot(first));
      await tap(ctx, const Offset(40, 422));
      expect(firstLine(tester), first);

      await tap(ctx, _middle);
      expect(find.byType(PlaceBar), findsOneWidget);
      expect(find.byType(BackArrow), findsOneWidget);
      expect(find.text(page(tester).progress), findsNWidgets(2));
      expect(find.text('2 of 3'), findsOneWidget);
      expect(ctx.platform.screenCare!.hasBars, isTrue);
      expectTargets(tester);
      final before = page(tester).page;

      await tap(ctx, _middle);
      expect(find.byType(PlaceBar), findsNothing);
      expect(page(tester).page, same(before), reason: 'no text moves for that');
      await ctx.back();
      expect(find.byType(BookScreen), findsNothing);
      expect(ctx.platform.screenCare!.hasBars, isTrue);
      await ctx.finish();
    });

    testWidgets('has nothing of the system over it but with the buttons, also in the book after it', (tester) async {
      final volumes = [
        for (final id in ['b1', 'b2']) newBook(id, extra: {'SeriesName': 'Roads'}),
      ];
      final ctx = await openBookOf(
        tester,
        item: {
          ...volumes.first,
          'UserData': {'PlaybackPositionTicks': textTicks(1)},
        },
        file: newStory(),
        extra: {
          'GET /Items': newPage(volumes),
          'GET /Items/b2': volumes.last,
          'POST /UserPlayedItems/b1': <String, Object?>{},
        },
        phone: _phone,
      );
      ctx.server.files['/Items/b2/File'] = newZip(newStory());
      bool hasBars() => ctx.platform.screenCare!.hasBars;
      expect(hasBars(), isFalse);

      await tap(ctx, _middle);
      expect(hasBars(), isTrue);
      await tap(ctx, _middle);
      expect(hasBars(), isFalse);

      await swipe(ctx, toLeft: true);
      await ctx.fingers.tap(tester.getCenter(find.text('Read Book b2')));
      await ctx.settle();
      expect(tester.widget<TextReader>(find.byType(TextReader)).item.id, 'b2');
      expect(hasBars(), isFalse);

      await ctx.back();
      expect(find.byType(BookScreen), findsNothing);
      expect(hasBars(), isTrue);
      await ctx.finish();
    });

    testWidgets('changes its size and its colours from there', (tester) async {
      final ctx = await open(tester);
      await tap(ctx, _middle);

      await tap(ctx, tester.getCenter(find.text(t('text_size'))));
      await tap(ctx, tester.getCenter(find.text(t('text_size_largest')).hitTestable()));
      expect(page(tester).page.look.fontSize, closeTo(30, 0.01));

      await ctx.settleMessages();
      await tap(ctx, tester.getCenter(find.text(t('page_colours'))));
      await tap(ctx, tester.getCenter(find.text(t('page_colours_sepia')).hitTestable()));
      expect(ctx.session.books.preferences.colours.value, PageColours.sepia);
      await ctx.finish();
    });

    testWidgets('is laid out anew at its place when the phone is turned', (tester) async {
      final ctx = await open(tester);
      final before = tester.widget<TextReader>(find.byType(TextReader)).reading.place.offset;

      tester.view.physicalSize = tester.view.physicalSize.flipped;
      await ctx.settle();

      final after = page(tester).page;
      expect(after.look.screen, const Size(844, 390));
      expect(before, inInclusiveRange(after.start, after.end));
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });

    testWidgets('has two columns on a tablet on its side, and one on it upright', (tester) async {
      final ctx = await open(tester, phone: const Size(1180, 820), edges: EdgeInsets.zero);
      expect(page(tester).page.look.columns, 2);

      tester.view.physicalSize = tester.view.physicalSize.flipped;
      await ctx.settle();
      expect(page(tester).page.look.columns, 1);
      await ctx.finish();
    });
  });

  group('a comic in the hand', () {
    double? scale(WidgetTester tester) => tester.widget<ComicSpread>(find.byType(ComicSpread).first).zoom?.scale;

    testWidgets('turns with a swipe and by its thirds', (tester) async {
      final ctx = await openComicBook(tester, phone: _phone);

      await swipe(ctx, toLeft: true);
      expect(shownPages(tester), [1]);
      await tap(ctx, const Offset(350, 422));
      expect(shownPages(tester), [2]);
      await swipe(ctx, toLeft: false);
      expect(shownPages(tester), [1]);
      await ctx.finish();
    });

    testWidgets('goes on the other way where it is read from right to left', (tester) async {
      final ctx = await openComicBook(tester, phone: _phone, page: 3);
      final BookPicture picture = tester.widget<Image>(find.byType(Image).first).image as BookPicture;
      expect(picture.box.height, isNotNull);
      await tap(ctx, _middle);
      for (final label in [t('comic_view'), t('reading_direction'), t('reading_direction_right_to_left')]) {
        await tap(ctx, tester.getCenter(find.text(label).hitTestable()));
        await ctx.settleMessages();
      }
      await ctx.back();
      await tap(ctx, _middle);
      expect(find.byType(PlaceBar), findsNothing);

      await swipe(ctx, toLeft: false);
      expect(shownPages(tester), [4]);
      await swipe(ctx, toLeft: true);
      expect(shownPages(tester), [3]);
      await ctx.finish();
    });

    testWidgets('grows between two fingers and moves about, and turns with the swipe after that', (tester) async {
      final ctx = await openComicBook(tester, phone: _phone);

      await ctx.fingers.pinch(_middle, scale: 3);
      await ctx.settle();
      expect(scale(tester), greaterThan(2));
      await swipe(ctx, toLeft: true, length: 80);
      expect(shownPages(tester), [0]);

      for (var i = 0; i < 4 && shownPages(tester).single == 0; i++) {
        await swipe(ctx, toLeft: true, length: 330);
      }
      expect(shownPages(tester), [1]);
      expect(scale(tester), isNull);
      await ctx.finish();
    });

    testWidgets('goes along a strip under a finger, and on to the next past its end', (tester) async {
      final ctx = await openComicBook(tester, phone: _phone, isStrip: true, count: 3);
      ComicStrip strip() => tester.widget<ComicStrip>(find.byType(ComicStrip).first);
      expect(strip().width, 1);

      await ctx.fingers.pull(const Offset(195, 700), const Offset(195, 500));
      await ctx.settle();
      expect(shownPages(tester), [0]);
      expect(strip().top, inExclusiveRange(0, 1));

      for (var i = 0; i < 6 && shownPages(tester).single == 0; i++) {
        await ctx.fingers.pull(const Offset(195, 780), const Offset(195, 80));
        await ctx.settle();
        await ctx.settlePictures();
      }
      expect(shownPages(tester), [1]);
      expect(strip().top, 0);

      await ctx.fingers.pull(const Offset(195, 200), const Offset(195, 700));
      await ctx.settle();
      await ctx.settlePictures();
      expect(shownPages(tester), [0]);
      expect(strip().top, 1);
      await ctx.finish();
    });

    testWidgets('is read once someone has pulled its last strip to the end', (tester) async {
      final ctx = await openComicBook(tester, phone: _phone, isStrip: true, count: 2, page: 1);
      ctx.server.answers['POST /UserPlayedItems/c1'] = <String, Object?>{};
      ComicStrip strip() => tester.widget<ComicStrip>(find.byType(ComicStrip).first);
      expect(shownPages(tester), [1]);

      for (var i = 0; i < 6 && strip().top < 1; i++) {
        await ctx.fingers.pull(const Offset(195, 700), const Offset(195, 500));
        await ctx.settle();
      }
      expect(strip().top, 1);
      expect(find.text(t('book_end')), findsNothing);
      await ctx.back();
      await ctx.settle();

      expect(ctx.server.to('/UserPlayedItems/c1'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('comes close with a button as well', (tester) async {
      final ctx = await openComicBook(tester, phone: _phone);

      await tap(ctx, _middle);
      await tap(ctx, tester.getCenter(find.text(t('zoom')).hitTestable()));
      expect(scale(tester), greaterThan(1));
      expect(find.byType(PlaceBar), findsNothing);

      await ctx.back();
      expect(scale(tester) ?? 1, 1);
      expect(find.byType(BookScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('shows two pages on a tablet on its side, until someone wants one', (tester) async {
      final ctx = await openComicBook(tester, phone: const Size(1180, 820), page: 2);
      expect(shownPages(tester), [1, 2]);

      tester.view.physicalSize = tester.view.physicalSize.flipped;
      await ctx.settle();
      expect(shownPages(tester), hasLength(1));
      tester.view.physicalSize = tester.view.physicalSize.flipped;
      await ctx.settle();
      expect(shownPages(tester), hasLength(2));

      ctx.session.books.preferences.comicView.value = ComicView.page;
      await ctx.settle();
      expect(shownPages(tester), hasLength(1));
      await ctx.finish();
    });
  });
}
