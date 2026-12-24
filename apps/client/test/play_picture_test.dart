import 'package:client/components/item_card.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/play_picture.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted, newSections;
import 'test_mouse.dart';

const _tablet = Size(1180, 820);
const _window = Size(1280, 800);

void main() {
  Finder shelf(String title) =>
      find.byWidgetPredicate((widget) => widget is ShelfRow && widget.title == title, description: 'the row "$title"');

  Finder card(String name, {required String row}) => find.descendant(
    of: shelf(row),
    matching: find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.name == name),
  );

  /// The other film that was begun.
  final begun = card('Film 1', row: 'Continue watching');

  final picture = find.descendant(of: begun, matching: find.byType(PlayPicture));

  Offset nameOf(WidgetTester tester, Finder card) => tester.getBottomLeft(card) + const Offset(20, -30);

  final player = find.byType(PlayerScreen);
  final page = find.byType(DetailsScreen);

  Future<TestContext> openHome(
    WidgetTester tester, {
    Size? phone,
    Size? window,
    Map<String, Object?> more = const {},
  }) async {
    final ctx = TestContext(tester, {
      // The first one may be above all rows.
      'GET /UserItems/Resume': newPage([newFilm(9), newFilm(1)]),
      ...more,
    });
    await ctx.start(phone: phone, window: window);
    return ctx;
  }

  group('in a row to go on with', () {
    testWidgets('a finger on the picture plays, and one on the name opens the page', (tester) async {
      final ctx = await openHome(tester, phone: _tablet);

      await ctx.fingers.tap(nameOf(tester, begun));
      await ctx.settle();
      expect((page.evaluate().length, player.evaluate().length), (1, 0));
      await ctx.back();
      await ctx.fingers.tap(tester.getCenter(picture));
      await ctx.settle();

      expect(player, findsOneWidget);
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('so does a mouse', (tester) async {
      final ctx = await openHome(tester, window: _window);
      final mouse = TestMouse(ctx);

      await mouse.moveTo(nameOf(tester, begun));
      await mouse.press();
      expect((page.evaluate().length, player.evaluate().length), (1, 0));
      await ctx.back();
      await mouse.click(picture);

      expect(player, findsOneWidget);
      await ctx.finish();
    });

    testWidgets('OK opens the page', (tester) async {
      final ctx = await openHome(tester, window: _window);

      await ctx.press([select]);

      expect((page.evaluate().length, player.evaluate().length), (1, 0));
      await ctx.finish();
    });

    testWidgets('holding the picture opens the menu and plays nothing, as the other button of the mouse does', (
      tester,
    ) async {
      final ctx = await openHome(tester, phone: _tablet);
      await ctx.fingers.hold(tester.getCenter(picture));
      await ctx.settle();
      expect(find.byType(OptionRow), findsWidgets);
      await ctx.back();

      await TestMouse(ctx).click(picture, button: kSecondaryButton);

      expect(find.byType(OptionRow), findsWidgets);
      expect(player, findsNothing);
      await ctx.finish();
    });

    testWidgets('the highlight goes to what was played', (tester) async {
      final ctx = await openHome(
        tester,
        phone: _tablet,
        more: {
          'GET /UserItems/Resume': newPage([newFilm(1), newFilm(2)]),
        },
      );
      await ctx.fingers.tap(
        tester.getCenter(
          find.descendant(
            of: card('Film 2', row: 'Continue watching'),
            matching: find.byType(PlayPicture),
          ),
        ),
      );
      await ctx.settle();
      await ctx.back();
      expect(player, findsNothing);

      await sendKey(tester, right);
      await ctx.settle();

      expect(highlighted(tester), 'Film 2');
      await ctx.finish();
    });

    testWidgets('a screen reader hears two things', (tester) async {
      final semantics = tester.ensureSemantics();
      final ctx = await openHome(tester, phone: _tablet);

      final play = tester.getSemantics(picture);
      expect(play, isSemantics(label: 'Play Film 1', isButton: true, hasTapAction: true));
      final card = tester.getSemantics(begun);
      expect(card.label, startsWith('Film 1'));
      expect(card.id, isNot(play.id));
      tester.semantics.tap(find.semantics.byLabel('Play Film 1'));
      await ctx.settle();

      expect(player, findsOneWidget);
      semantics.dispose();
      await ctx.finish();
    });

    testWidgets('a TV shows no sign', (tester) async {
      final ctx = await openHome(tester);

      expect(begun, findsOneWidget);
      expect(find.byType(PlayPicture), findsNothing);
      await ctx.finish();
    });

    testWidgets('there is none for someone who may not play', (tester) async {
      final ctx = await openHome(
        tester,
        phone: _tablet,
        more: {
          'GET /Users/Me': {
            'Id': 'u1',
            'Policy': {'EnableMediaPlayback': false},
          },
        },
      );

      expect(begun, findsOneWidget);
      expect(find.byType(PlayPicture), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('in a row to choose from the picture opens the page', (tester) async {
    final ctx = await openHome(tester, phone: _tablet);
    final film = card('Film 2', row: 'New in Films');
    expect(find.descendant(of: film, matching: find.byType(PlayPicture)), findsNothing);

    await ctx.fingers.tap(tester.getTopLeft(film) + const Offset(30, 30));
    await ctx.settle();

    expect((page.evaluate().length, player.evaluate().length), (1, 0));
    await ctx.finish();
  });

  testWidgets('the picture of what is on now leads to its channel, and not that of what is over', (tester) async {
    final now = tester.binding.clock.now();
    String at(int minutes) => now.add(Duration(minutes: minutes)).toUtc().toIso8601String();
    final ctx = await openHome(
      tester,
      phone: _tablet,
      more: {
        'GET /DisplayPreferences/usersettings': newSections(const ['livetv', 'latestmedia']),
        'GET /Users/Me': {
          'Id': 'u1',
          'Policy': {'EnableLiveTvAccess': true, 'EnableMediaPlayback': true},
        },
        'GET /LiveTv/Programs/Recommended': newPage([
          {'Id': 'p', 'Name': 'News', 'Type': 'Program', 'ChannelId': 'c', 'StartDate': at(-15), 'EndDate': at(15)},
          {'Id': 'q', 'Name': 'Old', 'Type': 'Program', 'ChannelId': 'c', 'StartDate': at(-30), 'EndDate': at(-15)},
        ]),
      },
    );

    expect(
      find.descendant(
        of: card('News', row: 'On now'),
        matching: find.byType(PlayPicture),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card('Old', row: 'On now'),
        matching: find.byType(PlayPicture),
      ),
      findsNothing,
    );
    await ctx.finish();
  });
}
