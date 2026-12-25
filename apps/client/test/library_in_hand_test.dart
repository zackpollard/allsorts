import 'dart:async';
import 'dart:math';

import 'package:client/components/item_card.dart';
import 'package:client/components/item_grid.dart';
import 'package:client/components/letter_rail.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/panel.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/toasts.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/screens/libraries_view.dart';
import 'package:client/screens/library_view.dart';
import 'package:client/screens/under_title.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart' show retryDelay;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'films_server.dart';
import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _small = Size(360, 640);
const _tablet = Size(820, 1180);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

/// How the letter under a finger is written.
final TextStyle _large = TextStyles.display.copyWith(height: 1);

void main() {
  Future<TestContext> open(
    WidgetTester tester, {
    int films = 1000,
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
    bool isOnly = false,
  }) async {
    final ctx = TestContext(tester, {
      'GET /Items': FilmsServer(films).answer,
      if (!isOnly)
        'GET /UserViews': newPage([
          {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
          {'Id': 'series', 'Name': 'Series', 'Type': 'CollectionFolder', 'CollectionType': 'tvshows'},
        ]),
    });
    await ctx.start(phone: phone, edges: edges, textScale: textScale);
    await ctx.openPlace('Films');
    ctx.services.hands!.useFinger();
    await ctx.settle();
    return ctx;
  }

  Iterable<Uri> lists(TestContext ctx) => ctx.server.to('/Items').map((request) => request.uri);

  Finder named(String name) => find.descendant(of: find.byType(TitleAbove), matching: find.text(name));

  String libraryOf(WidgetTester tester) => tester.widget<LibraryView>(find.byType(LibraryView)).view.id!;

  /// The letters are one strip for a finger, although each of them can be pressed.
  final letterKeys = find.descendant(of: find.byType(LetterRail), matching: find.byType(Pressable));

  Rect letters(WidgetTester tester) => tester.getRect(find.byType(LetterRail));

  Offset placeOfLetter(WidgetTester tester, String letter) {
    final place = letters(tester);
    return Offset(place.right - 10, place.top + place.height * (alphabet.indexOf(letter) + 0.5) / alphabet.length);
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  /// The films of the first row that is in sight whole.
  List<String> firstRow(TestContext ctx) {
    final cards = [
      for (final card in find.byType(ItemCard).evaluate())
        (ctx.placeOf(find.byElementPredicate((element) => element == card)), (card.widget as ItemCard).item.name!),
    ];
    final top = ctx.placeOf(find.byType(ItemGrid)).top;
    final whole = [...cards.where((card) => card.$1.top >= top - 1)];
    final first = whole.map((card) => card.$1.top).reduce(min);
    return [
      for (final (place, name) in whole)
        if (place.top == first) name,
    ];
  }

  group('the title', () {
    testWidgets('says how much is there, and leads straight to another library', (tester) async {
      final ctx = await open(tester);
      expect(named('1,000'), findsOneWidget);

      await tap(ctx, named('Films'));
      expect(ctx.choices, ['Films', 'Series']);
      await tap(ctx, find.descendant(of: find.byType(OptionRow), matching: find.text('Series')));

      expect(find.byType(OptionRow), findsNothing);
      expect(libraryOf(tester), 'series');
      expect(named('Series'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('does the same on a page of its own, which Back leaves for all libraries', (tester) async {
      final ctx = await open(tester);
      await ctx.openPlace('Libraries');
      await tap(ctx, find.text('Films').first);
      expect(libraryOf(tester), 'films');

      await tap(ctx, named('Films'));
      await tap(ctx, find.descendant(of: find.byType(OptionRow), matching: find.text('Series')));
      expect(libraryOf(tester), 'series');
      await ctx.back();

      expect(find.byType(LibrariesView), findsOneWidget);
      expect(find.byType(LibraryView), findsNothing);
      await ctx.finish();
    });

    testWidgets('leads nowhere from the only library', (tester) async {
      final ctx = await open(tester, isOnly: true);

      await tap(ctx, named('Films'));

      expect(find.byType(Panel), findsNothing);
      await ctx.finish();
    });

    testWidgets('is reached with the keys, and left the same way', (tester) async {
      final ctx = await open(tester);

      await ctx.press([up, up, up]);
      expect(tester.widget<Text>(named('Films')).style!.color, Palette.onFocus);
      await ctx.press([down, down]);
      expect(tester.widgetList<ItemCard>(find.byType(ItemCard)).where((card) => card.isFocused), hasLength(1));
      await ctx.press([up, up, up, select]);

      expect(ctx.choices, ['Films', 'Series']);
      await ctx.finish();
    });

    testWidgets('no longer says how much there is where something else is shown', (tester) async {
      final ctx = await open(tester);

      await tap(ctx, find.text('Suggestions'));

      expect(named('1,000'), findsNothing);
      await ctx.finish();
    });
  });

  group('the tools', () {
    testWidgets('go up with the list, and have everything', (tester) async {
      final ctx = await open(tester);
      expect(find.text('Name'), findsOneWidget);
      expectTargets(tester, except: letterKeys);

      await tap(ctx, find.byIcon(AppIcons.more));
      expect(ctx.choices, ['View', 'Play all', 'Surprise me', 'Search', 'Select several']);
      await ctx.back();
      await ctx.fingers.pull(const Offset(150, 700), const Offset(150, 200));
      await ctx.settle();

      expect(find.text('Name').hitTestable(), findsNothing);
      expect(named('Films').hitTestable(), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('of the last button do what they say', (tester) async {
      final ctx = await open(tester);

      await tap(ctx, find.byIcon(AppIcons.more));
      await tap(ctx, find.text('View'));

      expect(find.text('Wide pictures'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('say in passing why nothing can be shuffled', (tester) async {
      final ctx = await open(tester);
      ctx.server.answers['GET /Items'] = const ApiResponse(500);

      await tap(ctx, find.byIcon(AppIcons.shuffle));
      expect(find.text('Something went wrong'), findsOneWidget);
      await ctx.settle(noticeDuration);

      expect(find.text('Something went wrong'), findsNothing);
      await ctx.finish();
    });

    testWidgets('stay above the list on a tablet', (tester) async {
      final ctx = await open(tester, phone: _tablet);

      await ctx.fingers.pull(const Offset(400, 900), const Offset(400, 300));
      await ctx.settle();

      expect(find.text('Sort: Name').hitTestable(), findsOneWidget);
      expect(find.text('1,000 items').hitTestable(), findsOneWidget);
      await ctx.finish();
    });
  });

  group('a list', () {
    testWidgets('without anything says so below the tools', (tester) async {
      final ctx = await open(tester, films: 0);

      expect(find.text('Nothing here yet'), findsOneWidget);
      expect(find.text('Filter').hitTestable(), findsOneWidget);
      expect(find.byType(LetterRail), findsNothing);
      await ctx.finish();
    });

    testWidgets('of one film has neither letters nor anything to shuffle', (tester) async {
      final ctx = await open(tester, films: 1);

      expect(find.byType(ItemCard), findsOneWidget);
      expect(named('1'), findsOneWidget);
      expect(find.byType(LetterRail), findsNothing);
      await ctx.finish();
    });

    testWidgets('of 20,000 loads only what is passed slowly or stayed at', (tester) async {
      final ctx = await open(tester, films: 20000);
      final letters = tester.getRect(find.byType(LetterRail));
      final before = lists(ctx).length;

      final finger = await ctx.fingers.touch(Offset(letters.right - 8, letters.top + 5));
      for (var y = letters.top; y < letters.bottom - 4; y += 6) {
        await finger.moveTo(Offset(letters.right - 8, y));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await ctx.settle();
      await finger.up();
      await ctx.settle();

      expect(firstRow(ctx), contains(startsWith('Z')));
      // Where Z begins, what is there, and what is beside that.
      expect(lists(ctx).length - before, lessThanOrEqualTo(4));
      await ctx.finish();
    });

    testWidgets('keeps the film in view when the phone is turned, and turned back', (tester) async {
      final ctx = await open(tester);
      for (var i = 0; i < 6; i++) {
        await ctx.fingers.throwAcross(const Offset(150, 700), const Offset(150, 200));
        await ctx.settle(const Duration(seconds: 4));
      }
      final first = firstRow(ctx);
      expect(first, isNot(contains('10')));

      Future<void> turn(Size size, EdgeInsets edges) async {
        tester.view.physicalSize = size;
        setDevice(tester, edges: edges);
        await ctx.settle();
      }

      await turn(_phone.flipped, const EdgeInsets.only(left: 59, right: 59, bottom: 21));
      expect(firstRow(ctx).toSet().intersection(first.toSet()), isNotEmpty);
      await turn(_phone, _edges);

      expect(firstRow(ctx).toSet().intersection(first.toSet()), isNotEmpty);
      await ctx.finish();
    });
  });

  group('titles that do not come', () {
    /// A list whose films from 120 on are asked for and wait for [later], with the first of them in sight.
    Future<TestContext> openBefore(WidgetTester tester, Future<void> later) async {
      final ctx = await open(tester);
      final films = ctx.server.answers['GET /Items']! as Object? Function(ApiRequest);
      ctx.server.answers['GET /Items'] = (ApiRequest request) async {
        if (int.parse(request.uri.queryParameters['startIndex'] ?? '0') >= 120) {
          await later;
        }
        return films(request);
      };
      await ctx.fingers.tap(placeOfLetter(tester, 'C'));
      await ctx.settle();
      return ctx;
    }

    ScrollPosition list(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(of: find.byType(ItemGrid), matching: find.byType(Scrollable, skipOffstage: false)).first,
        )
        .position;

    testWidgets('leave the list under the finger, and are named where that is seen', (tester) async {
      final later = Completer<void>();
      final ctx = await openBefore(tester, later.future);
      final finger = await ctx.fingers.touch(const Offset(150, 700));
      for (var i = 0; i < 3; i++) {
        await finger.moveBy(const Offset(0, -100));
        await tester.pump();
      }
      expect(find.byType(EmptyCard), findsWidgets);
      final before = list(tester).pixels;

      later.completeError(const RequestRejected(500, ''));
      await tester.pump();
      await tester.pump();
      await finger.moveBy(const Offset(0, -50));
      await tester.pump();

      expect(list(tester).pixels, closeTo(before + 50, 0.1));
      await finger.up();
      await ctx.settle();
      expect(find.text('Something went wrong'), findsOneWidget);
      final (words, bar) = (tester.getRect(find.byType(Notice)), tester.getRect(find.byType(PlacesBar)));
      expect(words.bottom, inInclusiveRange(bar.top - 20, bar.top));
      expect(words.right, lessThan(letters(tester).left));
      await ctx.finish();
    });

    testWidgets('leave a list alone that was thrown, until they are there', (tester) async {
      final later = Completer<void>();
      final ctx = await openBefore(tester, later.future);
      await ctx.fingers.throwAcross(const Offset(150, 700), const Offset(150, 200));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(EmptyCard), findsWidgets);

      later.completeError(const ServerUnreachable(''));
      await tester.pump(const Duration(milliseconds: 16));
      final before = list(tester).pixels;
      await tester.pump(const Duration(milliseconds: 16));

      expect(list(tester).isScrollingNotifier.value, isTrue);
      expect(list(tester).pixels, greaterThan(before + 1));
      await ctx.settle();
      expect(find.text("Can't reach your server"), findsOneWidget);

      ctx.server.answers['GET /Items'] = FilmsServer(1000).answer;
      await ctx.settle(retryDelay * 2);
      expect(find.text("Can't reach your server"), findsNothing);
      expect(find.byType(EmptyCard), findsNothing);
      await ctx.finish();
    });
  });

  group('with keys', () {
    /// A narrow window of a computer.
    Future<TestContext> openWindow(WidgetTester tester) async {
      final ctx = TestContext(tester, {'GET /Items': FilmsServer(1000).answer});
      await ctx.start(window: const Size(560, 900));
      await ctx.openPlace('Films');
      return ctx;
    }

    Finder lit() => find.byWidgetPredicate((widget) => widget is ItemCard && widget.isFocused);

    void expectWhole(TestContext ctx) {
      final (list, card) = (ctx.placeOf(find.byType(ItemGrid)), ctx.placeOf(lit()));
      expect(card.top, greaterThanOrEqualTo(list.top));
      expect(card.bottom, lessThanOrEqualTo(list.bottom));
    }

    testWidgets('the highlighted film is whole in a window that was narrow', (tester) async {
      final ctx = await openWindow(tester);

      tester.view.physicalSize = const Size(1280, 900);
      await ctx.settle();
      await ctx.press([down, down, down, down, down]);

      expectWhole(ctx);
      await ctx.finish();
    });

    testWidgets('the tools come into sight from the letters, and the film again from there', (tester) async {
      final ctx = await openWindow(tester);
      await ctx.press([for (var i = 0; i < 5; i++) right, for (var i = 0; i < 13; i++) down, select]);
      expect(firstRow(ctx), contains(startsWith('M')));

      await ctx.press([for (var i = 0; i < 14; i++) up]);
      expect(ctx.isHighlighted('Sort: Name'), isTrue);
      expect(find.text('Sort: Name').hitTestable(), findsOneWidget);

      await ctx.press([down]);
      expect(tester.widget<ItemCard>(lit()).item.name, startsWith('M'));
      expectWhole(ctx);
      await ctx.finish();
    });
  });

  group('the letters', () {
    /// The one that is told apart from the others because the list is there.
    String? lit(WidgetTester tester) => tester
        .widgetList<Text>(find.descendant(of: find.byType(LetterRail), matching: find.byType(Text)))
        .where((text) => text.style!.color == Palette.accent)
        .map((text) => text.data)
        .singleOrNull;

    testWidgets('are as wide as a finger', (tester) async {
      final ctx = await open(tester);

      expect(letters(tester).width, greaterThanOrEqualTo(48));
      expect(letters(tester).right, _phone.width);
      await ctx.finish();
    });

    testWidgets('lead to their films with a tap', (tester) async {
      final ctx = await open(tester);
      expect(lit(tester), '#');

      await ctx.fingers.tap(placeOfLetter(tester, 'M'));
      await ctx.settle();

      expect(firstRow(ctx), contains(startsWith('M')));
      expect(lit(tester), 'M');
      await ctx.finish();
    });

    testWidgets('are lit at once, however long their films take', (tester) async {
      final ctx = await open(tester);
      final films = ctx.server.answers['GET /Items']! as Object? Function(ApiRequest);
      final later = Completer<void>();
      ctx.server.answers['GET /Items'] = (ApiRequest request) => later.future.then((_) => films(request));

      await ctx.fingers.tap(placeOfLetter(tester, 'M'));
      await tester.pump();
      expect(lit(tester), 'M');
      later.complete();
      await ctx.settle();

      expect(lit(tester), 'M');
      await ctx.finish();
    });

    testWidgets('that nobody has lead to the next films', (tester) async {
      final ctx = await open(tester);

      for (var i = 0; i < 2; i++) {
        await ctx.fingers.tap(placeOfLetter(tester, 'X'));
        await ctx.settle();

        expect(firstRow(ctx), contains(startsWith('Y')));
        expect(lit(tester), 'Y');
      }
      await ctx.finish();
    });

    testWidgets('are lit where the list ends before their films are at its top', (tester) async {
      final ctx = await open(tester, films: 78);

      for (final letter in ['Y', 'Z']) {
        await ctx.fingers.tap(placeOfLetter(tester, letter));
        await ctx.settle();

        expect(lit(tester), letter);
      }
      await ctx.fingers.pull(const Offset(150, 400), const Offset(150, 430));
      await ctx.settle();

      expect(lit(tester), firstRow(ctx).last[0]);
      expect(lit(tester), isNot('Z'));
      await ctx.finish();
    });

    testWidgets('show the one under the finger, and take the list along', (tester) async {
      final ctx = await open(tester);
      final large = find.byWidgetPredicate((widget) => widget is Text && widget.style == _large);

      final finger = await ctx.fingers.touch(placeOfLetter(tester, 'B'));
      await tester.pump();
      expect(tester.widget<Text>(large).data, 'B');
      await ctx.settle();
      expect(firstRow(ctx), contains(startsWith('B')));
      await finger.moveTo(placeOfLetter(tester, 'T'));
      await tester.pump();
      expect(tester.widget<Text>(large).data, 'T');
      expect(tester.getRect(large).right, lessThan(letters(tester).left));
      await ctx.settle();
      expect(firstRow(ctx), contains(startsWith('T')));
      await finger.up();
      await ctx.settle();

      expect(large, findsNothing);
      expect(lit(tester), 'T');
      expect(find.byType(LetterRail), findsOneWidget, reason: 'and nothing was opened');
      await ctx.finish();
    });

    testWidgets('leave the list at the one that the finger came back to', (tester) async {
      final ctx = await open(tester);
      final finger = await ctx.fingers.touch(placeOfLetter(tester, 'B'));
      await ctx.settle();

      await finger.moveTo(placeOfLetter(tester, 'T'));
      await tester.pump(letterDelay ~/ 2);
      await finger.moveTo(placeOfLetter(tester, 'B'));
      await ctx.settle();

      expect(firstRow(ctx), contains(startsWith('B')));
      await finger.up();
      await ctx.finish();
    });

    testWidgets('take the list along under a finger that trembles', (tester) async {
      final ctx = await open(tester);
      final finger = await ctx.fingers.touch(placeOfLetter(tester, 'T'));

      for (var i = 0; i < 20; i++) {
        await finger.moveBy(Offset(0, i.isEven ? 2 : -2));
        await tester.pump(letterDelay ~/ 4);
      }

      expect(firstRow(ctx), contains(startsWith('T')));
      await finger.up();
      await ctx.finish();
    });

    testWidgets('leave the list where it is when the system takes the finger away', (tester) async {
      final ctx = await open(tester);

      final finger = await ctx.fingers.touch(placeOfLetter(tester, 'T'));
      await tester.pump();
      await finger.cancel();
      await ctx.settle();

      expect(lit(tester), '#');
      await ctx.finish();
    });

    testWidgets('are told apart on a phone on its side, and still lead everywhere', (tester) async {
      final ctx = await open(tester, phone: _phone.flipped, edges: const EdgeInsets.only(right: 59, bottom: 21));
      final shown = [
        for (final text in tester.widgetList<Text>(
          find.descendant(of: find.byType(LetterRail), matching: find.byType(Text)),
        ))
          text.data!,
      ];
      expect(shown, hasLength(alphabet.length));
      expect(shown.where((letter) => letter == '·'), isNotEmpty);

      await ctx.fingers.tap(placeOfLetter(tester, 'N'));
      await ctx.settle();

      expect(firstRow(ctx), contains(startsWith('N')));
      expect(lit(tester), 'N');
      await ctx.finish();
    });

    testWidgets('follow a list that is thrown', (tester) async {
      final ctx = await open(tester, films: 200);

      for (var i = 0; i < 4; i++) {
        await ctx.fingers.throwAcross(const Offset(150, 700), const Offset(150, 200));
        await ctx.settle();
      }

      expect(lit(tester), firstRow(ctx).last[0]);
      expect(lit(tester), isNot('#'));
      await ctx.finish();
    });
  });

  for (final (size, textScale, columns) in [(_small, 1.0, 3), (_phone, 1.3, 2), (_phone, 2.0, 2)]) {
    testWidgets('fits on $size with texts of $textScale', (tester) async {
      final ctx = await open(tester, phone: size, textScale: textScale);

      expect(tester.takeException(), isNull);
      expect(firstRow(ctx), hasLength(columns));
      expectTargets(tester, except: letterKeys);
      await ctx.finish();
    });
  }
}
