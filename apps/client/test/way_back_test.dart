import 'package:client/app.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/dialog.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/home_view.dart';
import 'package:client/screens/photos/photo_controls.dart';
import 'package:client/screens/photos/photo_viewer.dart';
import 'package:client/screens/search_view.dart';
import 'package:client/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'books_test.dart' show firstLine, newBook, newStory, openBookOf;
import 'harness.dart';
import 'photos_test.dart' as photos;
import 'test_mouse.dart';

const _window = Size(1280, 800);
const _escape = LogicalKeyboardKey.escape;

void main() {
  /// Goes from a film to one like it, so that there are two pages to leave.
  Future<TestContext> openTwoPages(WidgetTester tester, {Size? window = _window}) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: window);
    for (final id in [4, 5]) {
      Navigator.of(
        tester.element(find.byType(HomeShell, skipOffstage: false)),
      ).push(screenRoute<void>(DetailsScreen(card: BaseItemDto(newFilm(id))))).ignore();
      await ctx.settle();
    }
    return ctx;
  }

  int pagesOf(WidgetTester tester) => find.byType(DetailsScreen, skipOffstage: false).evaluate().length;

  Future<void> pressWith(TestContext ctx, LogicalKeyboardKey? modifier, LogicalKeyboardKey key) async {
    if (modifier != null) {
      await ctx.tester.sendKeyDownEvent(modifier);
    }
    await ctx.tester.sendKeyEvent(key, platform: 'web');
    if (modifier != null) {
      await ctx.tester.sendKeyUpEvent(modifier);
    }
    await ctx.settleMessages();
    await ctx.settle();
  }

  group('leaves one page with', () {
    for (final (name, modifier, key) in [
      ('Escape', null, _escape),
      ('Alt and left', LogicalKeyboardKey.altLeft, left),
      ('Cmd and [', LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.bracketLeft),
      ('a key of its own', null, LogicalKeyboardKey.browserBack),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await openTwoPages(tester);
        expect(pagesOf(tester), 2);

        await pressWith(ctx, modifier, key);

        expect(pagesOf(tester), 1);
        await ctx.finish();
      });
    }
  });

  testWidgets('a key that is held down leaves one page', (tester) async {
    final ctx = await openTwoPages(tester);

    await tester.sendKeyDownEvent(_escape);
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyRepeatEvent(_escape);
      await ctx.settleMessages();
      await ctx.settle();
    }
    await tester.sendKeyUpEvent(_escape);

    expect(pagesOf(tester), 1);
    await ctx.finish();
  });

  testWidgets('a TV leaves the Back key of its remote to the system, which answers when it is let go', (tester) async {
    final ctx = await openTwoPages(tester, window: null);
    expect(find.byType(BackArrow), findsNothing);

    // It comes as Escape on a Samsung TV.
    for (final send in [tester.sendKeyDownEvent, tester.sendKeyUpEvent]) {
      expect(await send(_escape, platform: 'linux', physicalKey: PhysicalKeyboardKey.browserBack), isFalse);
      await ctx.settleMessages();
      await ctx.settle();
      expect(pagesOf(tester), 2);
    }
    await ctx.back();

    expect(pagesOf(tester), 1);
    await ctx.finish();
  });

  testWidgets('the arrow at the top leaves one page, and is not on the first', (tester) async {
    final ctx = await openTwoPages(tester);
    final mouse = TestMouse(ctx);
    expect(tester.getRect(find.byType(BackArrow)).right, lessThan(Sizes.gutter));
    expect(find.bySemanticsLabel('Back'), findsOneWidget);

    await mouse.click(find.byType(BackArrow));
    expect(pagesOf(tester), 1);
    await mouse.click(find.byType(BackArrow));

    expect(pagesOf(tester), 0);
    expect(find.byType(BackArrow), findsNothing);
    await ctx.finish();
  });

  testWidgets('on the first screen Back goes to its start, and never out of the app', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.press([up, left, select]);
    expect(find.byType(SearchView), findsOneWidget);

    // The first press leads the keys to the bar.
    await pressWith(ctx, null, _escape);
    expect(find.byType(SearchView), findsOneWidget);
    await pressWith(ctx, null, _escape);
    expect(find.byType(HomeView), findsOneWidget);
    await ctx.press([up]);
    await pressWith(ctx, null, _escape);

    expect(ctx.platform.exits, 0);
    expect(find.text('Close Everyfin?'), findsNothing);
    await ctx.finish();
  });

  testWidgets('with the mouse, the start is one press away, and there Back does nothing', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    final mouse = TestMouse(ctx);
    await mouse.click(find.byIcon(AppIcons.search));
    expect(find.byType(SearchView), findsOneWidget);
    await mouse.moveTo(const Offset(900, 600));

    await pressWith(ctx, null, _escape);
    expect(find.byType(HomeView), findsOneWidget);
    await mouse.pointAt(find.text('Film 1'));
    for (var i = 0; i < 2; i++) {
      await mouse.press(button: kBackMouseButton);
    }

    expect(ctx.isHighlighted('Home'), isFalse);
    expect(ctx.platform.exits, 0);
    expect(find.text('Close Everyfin?'), findsNothing);
    await ctx.finish();
  });

  testWidgets('Back does nothing where someone has to sign in first', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(isSignedIn: false, window: _window);

    await pressWith(ctx, null, _escape);

    expect(ctx.platform.exits, 0);
    await ctx.finish();
  });

  group('Ctrl and Q', () {
    const q = LogicalKeyboardKey.keyQ;

    testWidgets('closes the app from everywhere', (tester) async {
      final ctx = await openTwoPages(tester);
      await ctx.type('q');
      expect(ctx.platform.exits, 0);

      await pressWith(ctx, LogicalKeyboardKey.controlLeft, q);
      expect(ctx.platform.exits, 1);
      await ctx.chord(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyF);
      await pressWith(ctx, LogicalKeyboardKey.controlLeft, q);

      expect(ctx.platform.exits, 2);
      await ctx.finish();
    });

    for (final (where, window, menus) in [('on a TV', null, null), ('on a Mac', _window, FakeMenus())]) {
      testWidgets('does nothing $where', (tester) async {
        final ctx = TestContext(tester, const {});
        ctx.platform.menus = menus;
        await ctx.start(window: window);

        await pressWith(ctx, LogicalKeyboardKey.controlLeft, q);

        expect(ctx.platform.exits, 0);
        await ctx.finish();
      });
    }
  });

  testWidgets('with the mouse, Back leaves the page also from its corner', (tester) async {
    final ctx = await openTwoPages(tester);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(tester.getTopRight(find.byType(DetailsScreen)) + const Offset(-Sizes.gutter - 10, 47));

    await pressWith(ctx, null, _escape);

    expect(pagesOf(tester), 1);
    await ctx.finish();
  });

  group('a click beside', () {
    final menu = find.byWidgetPredicate((widget) => widget is OptionList);

    testWidgets('a menu closes it, and nothing else', (tester) async {
      final ctx = await openTwoPages(tester);
      final mouse = TestMouse(ctx);
      await mouse.click(find.text('More'));
      expect(menu, findsOneWidget);

      // The panel itself is not beside it.
      await mouse.moveTo(const Offset(1100, 20));
      await mouse.press();
      expect(menu, findsOneWidget);
      await mouse.moveTo(const Offset(300, 400));
      await mouse.press();

      expect(menu, findsNothing);
      expect(pagesOf(tester), 2);
      await ctx.finish();
    });

    testWidgets('a question is no answer', (tester) async {
      final ctx = await openTwoPages(tester);
      final mouse = TestMouse(ctx);
      final answer = confirm(tester.element(find.byType(DetailsScreen).last), question: 'Sure?', yes: 'Yes');
      await ctx.settle();

      await mouse.moveTo(tester.getCenter(find.text('Sure?')) + const Offset(0, -20));
      await mouse.press();
      expect(find.text('Sure?'), findsOneWidget);
      await mouse.moveTo(const Offset(20, 700));
      await mouse.press();

      expect(await answer, isFalse);
      expect(pagesOf(tester), 2);
      await ctx.finish();
    });

    testWidgets('a menu does not close it with the second half of the click that opened it', (tester) async {
      final ctx = await openTwoPages(tester);
      final place = tester.getCenter(find.text('More'));
      await tester.tapAt(place, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tapAt(place, kind: PointerDeviceKind.mouse);
      await ctx.settleMessages();
      await ctx.settle();

      expect(menu, findsOneWidget);
      await ctx.finish();
    });
  });

  group('while someone types', () {
    Future<TestContext> openSearch(WidgetTester tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: _window);
      await ctx.press([up, left, select]);
      return ctx;
    }

    testWidgets('a shortcut writes nothing', (tester) async {
      final ctx = await openSearch(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG, character: 'g');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await ctx.settle();

      expect(ctx.server.requests.where((request) => request.uri.queryParameters.containsKey('searchTerm')), isEmpty);
      await ctx.finish();
    });

    testWidgets('what is third on a key is written', (tester) async {
      final ctx = await openSearch(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altRight);
      await sendKey(tester, LogicalKeyboardKey.keyQ, character: '@');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await ctx.settle();

      expect(
        ctx.server.requests.map((request) => request.uri.queryParameters['searchTerm']).nonNulls,
        everyElement('@'),
      );
      expect(ctx.server.requests.any((request) => request.uri.queryParameters['searchTerm'] == '@'), isTrue);
      await ctx.finish();
    });
  });

  group('a book', () {
    Future<TestContext> open(WidgetTester tester) =>
        openBookOf(tester, item: newBook('b1'), file: newStory(), window: _window);

    testWidgets('turns with a click at its sides and with the wheel', (tester) async {
      final ctx = await open(tester);
      final mouse = TestMouse(ctx);
      final lines = <String>[firstLine(tester)];
      Future<void> note(Future<void> act) async {
        await act;
        lines.add(firstLine(tester));
      }

      await mouse.moveTo(const Offset(1200, 400));
      await tester.pump(doublePressDelay);
      await note(mouse.press());
      await note(mouse.press());
      await mouse.moveTo(const Offset(80, 400));
      await note(mouse.press());
      await note(mouse.scroll(53));
      await note(mouse.scroll(-53));

      expect(lines.toSet(), hasLength(3));
      expect(lines, [lines[0], lines[1], lines[2], lines[1], lines[2], lines[1]]);
      await ctx.finish();
    });

    testWidgets('shows its buttons with a click in the middle, and Back leaves it all the same', (tester) async {
      final ctx = await open(tester);
      final mouse = TestMouse(ctx);
      await tester.pump(doublePressDelay);
      await mouse.moveTo(const Offset(640, 400));
      await mouse.press();
      expect(find.byType(ButtonRow), findsOneWidget);

      await mouse.press();
      expect(find.byType(ButtonRow), findsNothing);
      await mouse.press();
      await mouse.click(find.byType(BackArrow));

      expect(find.byType(HomeView), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('with keys, Back puts the buttons away first', (tester) async {
      final ctx = await open(tester);
      await ctx.press([down]);
      expect(find.byType(ButtonRow), findsOneWidget);

      await pressWith(ctx, null, _escape);
      expect(find.byType(ButtonRow), findsNothing);
      expect(find.byType(HomeView), findsNothing);
      await pressWith(ctx, null, _escape);

      expect(find.byType(HomeView), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('hides a pointer that rests on it, and the arrow with it', (tester) async {
      final ctx = await open(tester);
      final mouse = TestMouse(ctx);
      await mouse.moveTo(const Offset(640, 400));
      expect(find.byType(BackArrow), findsOneWidget);

      await ctx.settle(controlsTimeout);

      expect(mouse.isShown, isFalse);
      expect(find.byType(BackArrow), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('photos turn with a click at the sides and with the wheel, and the middle shows the buttons', (
    tester,
  ) async {
    final ctx = await photos.openLibrary(tester, window: _window);
    await ctx.press([right, right, select]);
    final mouse = TestMouse(ctx);
    final first = photos.shown(tester);
    await tester.pump(doublePressDelay);

    await mouse.moveTo(const Offset(1200, 400));
    await mouse.press();
    final second = photos.shown(tester);
    expect(second, isNot(first));
    await mouse.moveTo(const Offset(80, 400));
    await mouse.press();
    expect(photos.shown(tester), first);
    await mouse.scroll(53);
    expect(photos.shown(tester), second);

    await mouse.moveTo(const Offset(640, 400));
    await mouse.press();
    expect(tester.widget<PhotoControls>(find.byType(PhotoControls)).actions, isNotNull);
    await pressWith(ctx, null, _escape);
    expect(find.byType(PhotoViewer), findsNothing);
    await ctx.finish();
  });

  testWidgets('what shows nothing but the arrow is still a page for a mouse', (tester) async {
    final ctx = await openTwoPages(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.byType(BackArrow));

    expect(mouse.cursor, SystemMouseCursors.click);
    expect(find.byType(ItemCard), findsWidgets);
    await ctx.finish();
  });
}
