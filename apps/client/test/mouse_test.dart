import 'package:client/components/item_card.dart';
import 'package:client/components/item_grid.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/constants.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'home_rows_test.dart' show countRows, newLibraries;
import 'home_view_test.dart' show highlighted;
import 'test_mouse.dart';

void main() {
  const window = Size(1280, 800);

  Finder card(String name) => find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.name == name);

  double offsetOf(WidgetTester tester, Finder inside) =>
      Scrollable.of(tester.element(inside.first), axis: Axis.vertical).position.pixels;

  /// The one the remote is on.
  Finder marked() => find.byWidgetPredicate((widget) => widget is ItemCard && widget.isFocused).hitTestable();

  /// The first page someone sees, with rows of films below each other.
  Future<TestContext> openHome(WidgetTester tester, {Size? window = window, int rows = 3}) async {
    final ctx = TestContext(tester, newLibraries(rows));
    await ctx.start(window: window);
    return ctx;
  }

  /// The only library, with a hundred films.
  Future<TestContext> openLibrary(WidgetTester tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: window);
    await ctx.press([up, right, select]);
    return ctx;
  }

  testWidgets('the highlight goes to what the mouse points at, and nothing scrolls', (tester) async {
    final ctx = await openHome(tester);
    final mouse = TestMouse(ctx);
    expect(highlighted(tester), 'Film 1');
    expect(mouse.isShown, isTrue);

    await mouse.pointAt(card('Film 4').last);

    expect(highlighted(tester), 'Film 4');
    expect(tester.widgetList<ItemCard>(find.byType(ItemCard)).where((card) => card.isFocused), hasLength(1));
    expect(offsetOf(tester, card('Film 4')), 0);
    expect(mouse.cursor, SystemMouseCursors.click);
    await ctx.finish();
  });

  testWidgets('hovering builds the cards it is between, and no row or page', (tester) async {
    final ctx = await openHome(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(card('Film 2').last);

    expect(await countRows(() => mouse.pointAt(card('Film 3').last)), 0);
    expect(await countBuilt<HomeView>(() => mouse.pointAt(card('Film 4').last)), 0);
    expect(await countBuilt<PictureCard>(() => mouse.pointAt(card('Film 3').last)), 2);
    expect(
      await countBuilt<PictureCard>(() => mouse.moveTo(tester.getCenter(card('Film 3').last) + const Offset(9, 9))),
      0,
    );
    await ctx.finish();
  });

  testWidgets('hovering a grid builds the two cards it is between', (tester) async {
    final ctx = await openLibrary(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(card('Film 2'));

    expect(await countBuilt<PictureCard>(() => mouse.pointAt(card('Film 3'))), 2);
    expect(await countBuilt<PictureCard>(() => mouse.pointAt(card('Film 9'))), 2);
    final withinTheCard = tester.getCenter(card('Film 9')) + const Offset(9, 9);
    expect(await countBuilt<ItemGrid>(() => mouse.moveTo(withinTheCard)), 0);
    await ctx.finish();
  });

  testWidgets('a click on what helps after a failure does the same as OK', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: window);
    final films = ctx.server.answers['GET /Items'];
    ctx.server.answers['GET /Items'] = 500;
    await ctx.press([up, right, select]);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.text('Try again'));
    expect(mouse.cursor, SystemMouseCursors.click);
    expect(card('Film 1'), findsNothing);

    ctx.server.answers['GET /Items'] = films;
    await mouse.press();

    expect(card('Film 1'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a page that opens under a mouse at rest keeps its own highlight', (tester) async {
    final ctx = await openHome(tester);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(const Offset(700, 500));

    await ctx.press([up, right, select]);

    expect(highlighted(tester), 'Film 0');
    expect(mouse.isShown, isFalse);
    await ctx.finish();
  });

  for (final (name, leave) in [
    ('Escape', (TestContext ctx, TestMouse mouse) => ctx.press([LogicalKeyboardKey.escape])),
    ('Alt and left', (TestContext ctx, TestMouse mouse) => ctx.chord(LogicalKeyboardKey.altLeft, left)),
    ('its button for that', (TestContext ctx, TestMouse mouse) => mouse.press(button: kBackMouseButton)),
    ('nothing, because it is over', (TestContext ctx, TestMouse mouse) => ctx.back()),
  ]) {
    testWidgets('a page that is left after the wheel with $name shows what was opened there', (tester) async {
      final ctx = await openHome(tester);
      final mouse = TestMouse(ctx);
      final other = tester.getCenter(card('Film 4').last);
      await mouse.click(card('Film 2').last);
      expect(find.byType(DetailsScreen), findsOneWidget);
      await mouse.moveTo(other);
      await mouse.scroll(120);

      await leave(ctx, mouse);
      await ctx.settleMessages();
      await ctx.settle();

      expect(find.byType(DetailsScreen), findsNothing);
      expect(highlighted(tester), 'Film 2');
      expect(mouse.isShown, isTrue);
      await ctx.finish();
    });
  }

  testWidgets('after the wheel, an arrow goes on from what is on the screen', (tester) async {
    final ctx = await openLibrary(tester);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(const Offset(4, 500));
    await mouse.scroll(1200);
    final offset = offsetOf(tester, find.byType(ItemCard));
    expect(offset, 1200);

    final first = highlighted(tester);
    expect(tester.getRect(card(first!)).top, greaterThan(0));
    await ctx.press([down]);

    expect(int.parse(highlighted(tester)!.split(' ').last), greaterThan(int.parse(first.split(' ').last)));
    expect(offsetOf(tester, find.byType(ItemCard)), closeTo(offset, 400));
    await ctx.finish();
  });

  testWidgets('what comes under the mouse while the wheel turns has the highlight', (tester) async {
    final ctx = await openLibrary(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(card('Film 1'));
    final place = tester.getCenter(card('Film 1'));

    await mouse.scroll(1200);

    expect(tester.getRect(card(highlighted(tester)!)).inflate(20).contains(place), isTrue);
    await ctx.finish();
  });

  testWidgets('rows that were scrolled away hand the remote on to one that is there', (tester) async {
    final ctx = await openHome(tester, rows: 12);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(const Offset(4, 500));
    await mouse.scroll(2000);

    final offset = offsetOf(tester, marked());
    expect(offset, greaterThan(1500));
    await ctx.press([down]);

    expect(offsetOf(tester, marked()), inInclusiveRange(offset, offset + 700));
    await ctx.finish();
  });

  testWidgets('the other button opens the menu of a card', (tester) async {
    final ctx = await openHome(tester);
    final mouse = TestMouse(ctx);

    await mouse.click(card('Film 4').last, button: kSecondaryButton);

    expect(find.byWidgetPredicate((widget) => widget is OptionList), findsOneWidget);
    await ctx.back();
    expect(highlighted(tester), 'Film 4');
    await ctx.finish();
  });

  testWidgets('a finger that stays on a card opens its menu, and one that lifts opens the card', (tester) async {
    final ctx = await openHome(tester);
    final menu = find.byWidgetPredicate((widget) => widget is OptionList);
    final place = tester.getCenter(card('Film 4').last);

    final finger = await tester.startGesture(place);
    await ctx.settle();
    expect(menu, findsOneWidget);
    await finger.up();
    await ctx.settle();
    expect(menu, findsOneWidget, reason: 'it waits for a choice');
    await ctx.back();

    await tester.tapAt(place);
    await ctx.settle();
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a mouse button that is held down is no finger', (tester) async {
    final ctx = await openHome(tester);

    final button = await tester.startGesture(tester.getCenter(card('Film 4').last), kind: PointerDeviceKind.mouse);
    await ctx.settle();

    expect(find.byWidgetPredicate((widget) => widget is OptionList), findsNothing);
    await button.up();
    await ctx.settle();
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a double click opens one page', (tester) async {
    final ctx = await openHome(tester);
    await tester.pump(doublePressDelay);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(card('Film 4').last);
    final place = tester.getCenter(card('Film 4').last);
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(place, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 150));
    }
    await ctx.settle();

    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.back();
    expect(find.byType(DetailsScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('pointing at a tab does not open it, and a click does', (tester) async {
    final ctx = await openLibrary(tester);
    final mouse = TestMouse(ctx);
    final asked = ctx.server.to('/Genres').length;

    await mouse.pointAt(find.text('Genres'));
    expect(ctx.server.to('/Genres'), hasLength(asked));
    await mouse.press();

    expect(ctx.server.to('/Genres'), hasLength(greaterThan(asked)));
    await ctx.finish();
  });

  testWidgets('a key hides the pointer, and the mouse brings it back', (tester) async {
    final ctx = await openHome(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(card('Film 4').last);
    expect(mouse.isShown, isTrue);

    for (final (key, isShown) in [(LogicalKeyboardKey.shiftLeft, true), (left, false)]) {
      await ctx.press([key]);
      expect(mouse.isShown, isShown, reason: key.debugName);
    }
    expect(mouse.cursor, SystemMouseCursors.none);
    expect(highlighted(tester), 'Film 3');

    await mouse.pointAt(card('Film 5').last);
    expect(mouse.isShown, isTrue);
    expect(mouse.cursor, SystemMouseCursors.click);

    // The mouse can go back as well.
    await ctx.press([LogicalKeyboardKey.escape]);
    await ctx.settleMessages();
    expect(mouse.isShown, isTrue);
    await ctx.finish();
  });

  testWidgets('the button for going back leaves one page', (tester) async {
    final ctx = await openHome(tester);
    final mouse = TestMouse(ctx);
    await mouse.click(card('Film 4').last);
    expect(find.byType(DetailsScreen), findsOneWidget);

    await mouse.press(button: kBackMouseButton);

    expect(find.byType(DetailsScreen), findsNothing);
    expect(find.byType(HomeView), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a TV does none of it', (tester) async {
    final ctx = await openHome(tester, window: null);
    final mouse = TestMouse(ctx);

    await mouse.pointAt(card('Film 4').last);
    expect(highlighted(tester), 'Film 1');
    expect(mouse.cursor, SystemMouseCursors.basic);
    await mouse.press(button: kSecondaryButton);
    expect(find.byWidgetPredicate((widget) => widget is OptionList), findsNothing);
    await mouse.click(card('Film 1').hitTestable());

    expect(find.byType(DetailsScreen), findsOneWidget);
    await mouse.press(button: kBackMouseButton);
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });
}
