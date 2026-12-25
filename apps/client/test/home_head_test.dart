import 'dart:async';

import 'package:client/components/backdrop.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/button_tiles.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/item_heading.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/components/shelves_with_heading.dart';
import 'package:client/icons.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_head.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _smallPhone = Size(360, 640);
const _tablet = Size(820, 1180);
const _lying = Size(844, 390);

Map<String, Object?> _episode(int number, {Duration position = Duration.zero}) => {
  ...newFilm(number),
  'Name': 'Low Water',
  'Type': 'Episode',
  'SeriesName': 'Harbour Lights',
  'SeriesId': 'series',
  'ParentIndexNumber': 2,
  'IndexNumber': 3,
  'UserData': {'PlaybackPositionTicks': position.inTicks},
};

void main() {
  final head = find.byType(HomeHead);
  Finder inHead(Finder what) => find.descendant(of: head, matching: what);

  List<String> namesIn(WidgetTester tester, String title) => [
    for (final card in tester.widgetList<ItemCard>(
      find.descendant(
        of: find.ancestor(of: find.text(title), matching: find.byType(ShelfRow)),
        matching: find.byType(ItemCard),
      ),
    ))
      card.item.name!,
  ];

  Future<TestContext> open(
    WidgetTester tester, {
    Size? phone = _phone,
    Size? window,
    double textScale = 1,
    Map<String, Object?> answers = const {},
  }) async {
    final ctx = TestContext(tester, answers);
    await ctx.start(phone: phone, window: window, textScale: textScale);
    return ctx;
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  group('the head of home', () {
    testWidgets('is what was begun last, with how much is left, and its row begins with the second', (tester) async {
      final ctx = await open(
        tester,
        answers: {
          'GET /UserItems/Resume': newPage([
            _episode(1, position: const Duration(minutes: 66)),
            newFilm(2),
            newFilm(3),
          ]),
        },
      );

      expect(inHead(find.text('Harbour Lights')), findsOneWidget);
      for (final text in ['Low Water', 'S2 E3     1h 30m     24 min left', 'Resume']) {
        expect(inHead(find.text(text, findRichText: true)), findsOneWidget, reason: text);
      }
      expect(namesIn(tester, 'Continue watching'), ['Film 2', 'Film 3']);
      expect(tester.widget<Backdrop>(find.byType(Backdrop)).artwork, isNull);
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('has no row below it with nothing but itself', (tester) async {
      final ctx = await open(tester);

      expect(inHead(find.text('Film 1')), findsOneWidget);
      expect(find.text('Continue watching'), findsNothing);
      expect(namesIn(tester, 'New in Films').first, 'Film 1');
      await ctx.finish();
    });

    testWidgets('is the next episode when nothing was begun, then the newest film, and else is not there', (
      tester,
    ) async {
      for (final (next, latest, name, row) in [
        ([_episode(1), newFilm(2)], [newFilm(3)], 'Harbour Lights', 'Next up'),
        (<Map<String, Object?>>[], [newFilm(3), newFilm(4)], 'Film 3', 'New in Films'),
      ]) {
        final ctx = await open(
          tester,
          answers: {
            'GET /UserItems/Resume': newPage(const []),
            'GET /Shows/NextUp': newPage(next),
            'GET /Items/Latest': latest,
          },
        );
        expect(inHead(find.text(name)), findsOneWidget);
        expect(inHead(find.text('Play')), findsOneWidget);
        expect(inHead(find.byIcon(AppIcons.replay)), findsNothing);
        expect(namesIn(tester, row), hasLength(1));
        await ctx.finish();
      }

      final ctx = await open(
        tester,
        answers: {
          'GET /UserViews': newPage([
            {'Id': 'series', 'Name': 'Series', 'Type': 'CollectionFolder', 'CollectionType': 'tvshows'},
          ]),
          'GET /UserItems/Resume': newPage(const []),
        },
      );
      expect(head, findsNothing);
      expect(tester.getRect(find.byType(ShelfTitle).first).top, inInclusiveRange(8, 40));
      await ctx.finish();
    });

    testWidgets('goes on with it, starts over, or has everything else under its last button', (tester) async {
      for (final (button, isResumed) in [(find.text('Resume'), true), (find.byIcon(AppIcons.replay), false)]) {
        final ctx = await open(tester);
        await tap(ctx, inHead(button));

        expect(find.byType(PlayerScreen), findsOneWidget);
        expect(ctx.platform.player.sessions.single.log.contains('seek 1800'), isResumed);
        await ctx.finish();
      }

      final ctx = await open(tester);
      await tap(ctx, inHead(find.byIcon(AppIcons.more)));
      expect(find.byType(OptionRow), findsWidgets);
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('leads to its page by its name, and to its menu when that is held', (tester) async {
      final ctx = await open(tester);
      await tap(ctx, inHead(find.text('Film 1')));
      expect(find.byType(DetailsScreen), findsOneWidget);
      await ctx.back();

      await ctx.fingers.hold(tester.getCenter(inHead(find.text('Film 1'))));
      await ctx.settle();

      expect(find.byType(OptionRow), findsWidgets);
      await ctx.finish();
    });

    testWidgets('keeps its place while it is not known yet, and waits for no row that comes after it', (tester) async {
      final begun = Completer<Object?>();
      final ctx = await open(
        tester,
        answers: {
          'GET /DisplayPreferences/usersettings': {
            'CustomPrefs': {
              for (var i = 0; i < 10; i++) 'homesection$i': 'none',
              'homesection0': 'latestmedia',
              'homesection1': 'resume',
            },
          },
          'GET /UserItems/Resume': (ApiRequest _) => begun.future,
        },
      );
      final top = tester.getRect(find.text('New in Films')).top;
      expect(inHead(find.byType(ItemHeading)), findsNothing);
      expect(top, greaterThan(_phone.height * 0.4));

      begun.complete(newPage([newFilm(5), newFilm(6)]));
      await ctx.settle();

      expect(inHead(find.text('Film 5')), findsOneWidget);
      expect(tester.getRect(find.text('New in Films')).top, top);
      await ctx.finish();
    });

    testWidgets('asks for its large picture as soon as it is known, and a TV once its highlight rests', (tester) async {
      Map<String, Object?> film(int number) => {
        ...newFilm(number),
        'BackdropImageTags': ['large'],
        'ImageTags': {'Thumb': 'small'},
      };
      for (final (phone, number) in [(_phone, 1), (null, 2)]) {
        final begun = Completer<Object?>();
        final ctx = TestContext(tester, {'GET /UserItems/Resume': (ApiRequest _) => begun.future});
        final pictures = ctx.servePictures();
        await ctx.start(phone: phone);
        bool isAsked() => pictures.requests.any((uri) => uri.path == '/Items/m$number/Images/Backdrop');

        begun.complete(newPage([film(1), film(2)]));
        if (phone == null) {
          await ctx.settle();
          await sendKey(tester, right);
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));

        expect(isAsked(), phone != null);
        await ctx.settle();
        expect(isAsked(), isTrue);
        await ctx.finish();
      }
    });

    testWidgets('is part of the list: a finger scrolls it away and pulls it down', (tester) async {
      final ctx = await open(
        tester,
        answers: {
          'GET /UserViews': newPage([
            for (var i = 0; i < 5; i++)
              {'Id': 'films$i', 'Name': 'Films $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
          ]),
        },
      );
      final buttons = tester.getCenter(inHead(find.text('Resume')));
      final asked = ctx.server.to('/UserItems/Resume').length;

      await ctx.fingers.pull(buttons, buttons - const Offset(0, 300));
      await ctx.settle();
      expect(tester.getCenter(inHead(find.text('Resume'))).dy, lessThan(buttons.dy - 200));
      expect(ctx.server.to('/UserItems/Resume'), hasLength(asked));

      await tap(ctx, find.descendant(of: find.byType(PlacesBar), matching: find.text('Home')));
      expect(tester.getCenter(inHead(find.text('Resume'))), buttons);
      await ctx.fingers.pull(const Offset(200, 100), const Offset(200, 420));
      await ctx.settle();
      expect(ctx.server.to('/UserItems/Resume').length, greaterThan(asked));
      await ctx.finish();
    });

    testWidgets('has gone up out of sight as soon as the keys are in the rows, and is what it was after them', (
      tester,
    ) async {
      final ctx = await open(
        tester,
        phone: null,
        window: const Size(480, 700),
        answers: {
          'GET /UserViews': newPage([
            for (var i = 0; i < 5; i++)
              {'Id': 'films$i', 'Name': 'Films $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
          ]),
        },
      );
      expect(inHead(find.text('Film 1')), findsOneWidget);

      await ctx.press([down]);
      expect(head, findsNothing);
      await ctx.press([right, right]);

      expect(
        tester.widgetList<ItemCard>(find.byType(ItemCard)).singleWhere((card) => card.isFocused).item.name,
        'Film 3',
      );
      await ctx.press([up]);
      expect(inHead(find.text('Film 1')).hitTestable(), findsOneWidget);
      await ctx.press([select]);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is above the first row on every phone and tablet, in one line of buttons, with large texts too', (
      tester,
    ) async {
      for (final (size, textScale) in [(_smallPhone, 1.0), (_smallPhone, 2.0), (_phone, 1.3), (_tablet, 1.0)]) {
        final ctx = await open(tester, phone: size, textScale: textScale);

        final buttons = tester.getRect(inHead(find.byType(ButtonRow)));
        expect(buttons.bottom, lessThan(tester.getRect(find.byType(ShelfTitle).first).top));
        expect(find.byType(ShelvesWithHeading), findsNothing);
        if (size != _tablet) {
          final all = tester.widgetList<BroadButton>(inHead(find.byType(BroadButton)));
          expect([for (final button in all) button.isIconOnly], [false, true, true]);
        }
        expectTargets(tester);
        await ctx.finish();
      }
    });

    testWidgets('leaves a phone on its side to the rows', (tester) async {
      final ctx = await open(tester, phone: _lying);

      expect(head, findsNothing);
      expect(namesIn(tester, 'Continue watching'), ['Film 1']);
      final row = tester.getRect(find.byType(ShelfRow).first);
      expect((row.top >= 0, row.bottom <= _lying.height), (true, true));
      await ctx.finish();
    });

    testWidgets('leaves someone at the row they were on when the phone is turned, and turned back', (tester) async {
      final ctx = await open(
        tester,
        answers: {
          'GET /UserViews': newPage([
            for (var i = 0; i < 8; i++)
              {'Id': 'films$i', 'Name': 'Films $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
          ]),
          'GET /UserItems/Resume': newPage([newFilm(1), newFilm(2)]),
        },
      );
      Future<void> scroll(double way) async {
        await ctx.fingers.pull(Offset(200, 100 + way), const Offset(200, 100));
        await ctx.settle();
      }

      /// In the first frame after it, because nothing may move there.
      Future<double> turn(Size size, String row) async {
        await ctx.settle();
        tester.view.physicalSize = size;
        await tester.pump();
        return tester.getRect(find.text(row)).top;
      }

      // The head is half gone, so the rows begin where it did.
      await scroll(250);
      final first = tester.getRect(find.text('Continue watching')).top;
      expect(await turn(_lying, 'Continue watching'), inInclusiveRange(0, 20));
      expect(await turn(_phone, 'Continue watching'), moreOrLessEquals(first));

      await scroll(500);
      final top = tester.getRect(find.text('New in Films 1')).top;
      expect(top, inInclusiveRange(0, _lying.height));
      expect(await turn(_lying, 'New in Films 1'), inInclusiveRange(0, top), reason: 'so that all of it is in sight');
      expect(await turn(_phone, 'New in Films 1'), moreOrLessEquals(top));
      await ctx.finish();
    });

    testWidgets('is not on a TV, nor in the wide window of a computer that has no touchscreen', (tester) async {
      for (final window in [null, const Size(1280, 800)]) {
        final ctx = await open(tester, phone: null, window: window);
        expect(find.byType(ShelvesWithHeading), findsOneWidget);
        expect(head, findsNothing);
        await ctx.finish();
      }
    });
  });
}
