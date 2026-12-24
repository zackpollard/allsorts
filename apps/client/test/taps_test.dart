import 'package:client/components/card_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/constants.dart';
import 'package:client/screens/details_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'home_rows_test.dart' show newLibraries;
import 'test_mouse.dart';

const _phone = Size(390, 844);
const _tablet = Size(1180, 820);
const _window = Size(1280, 800);

/// What fingers do on pages that move and change, and a mouse with them.
void main() {
  final card = find.byType(ItemCard);
  final page = find.byType(DetailsScreen, skipOffstage: false);
  final menu = find.byType(OptionRow);

  Finder film(String name) => find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.name == name);

  Future<TestContext> openHome(WidgetTester tester, {Size? phone = _phone, Size? window, int rows = 8}) async {
    final ctx = TestContext(tester, newLibraries(rows));
    await ctx.start(phone: phone, window: window);
    return ctx;
  }

  group('a list that was thrown', () {
    for (final (name, axis, by) in [
      ('up', Axis.vertical, const Offset(0, -300)),
      ('sideways', Axis.horizontal, const Offset(-250, 0)),
    ]) {
      testWidgets('$name stops with a tap that opens nothing, and the next one does', (tester) async {
        final ctx = await openHome(tester);
        final row = find.byType(CardRow).first;
        final from = axis == Axis.vertical ? const Offset(300, 600) : tester.getCenter(row) + const Offset(120, 0);
        double offset() => Scrollable.of(
          tester.element(find.descendant(of: row, matching: card).first),
          axis: axis,
        ).position.pixels;

        await ctx.fingers.throwAcross(from, from + by);
        await tester.pump(const Duration(milliseconds: 50));
        final before = offset();
        await tester.pump(const Duration(milliseconds: 16));
        expect(offset(), isNot(before));
        await ctx.fingers.tap(from);
        final stopped = offset();
        await ctx.settle();
        expect((offset(), page.evaluate().length), (stopped, 0));
        await ctx.fingers.tap(from);
        await ctx.settle();

        expect(page, findsOneWidget);
        await ctx.finish();
      });
    }
  });

  group('on a page that has just opened', () {
    /// A film with another like it, whose page looks the same.
    Future<(TestContext, Offset)> openFilm(WidgetTester tester, {Size? phone, Size? window}) async {
      final ctx = await openHome(tester, phone: phone, window: window, rows: 1);
      await ctx.press([if (phone != null) down, select, down, down, down]);
      expect(film('Film 50').hitTestable(), findsOneWidget);
      return (ctx, tester.getCenter(film('Film 50')));
    }

    Future<void> press(TestContext ctx, PointerDeviceKind kind, Offset place) async {
      final finger = await ctx.tester.startGesture(place, kind: kind);
      await finger.up();
      if (kind == PointerDeviceKind.mouse) {
        await finger.removePointer();
      }
      for (var i = 0; i < 10; i++) {
        await ctx.tester.pump(const Duration(milliseconds: 25));
      }
    }

    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      final (Size? phone, Size? window) = kind == PointerDeviceKind.touch ? (_tablet, null) : (null, _window);

      testWidgets('the second half of a double press with a ${kind.name} opens nothing', (tester) async {
        final (ctx, place) = await openFilm(tester, phone: phone, window: window);

        await press(ctx, kind, place);
        await press(ctx, kind, place + const Offset(6, 6));
        await ctx.settle();

        expect(page, findsNWidgets(2));
        await ctx.finish();
      });

      testWidgets('the first press with a ${kind.name} counts, however quick it is', (tester) async {
        final (ctx, place) = await openFilm(tester, phone: phone, window: window);

        await press(ctx, kind, place);
        final play = find.text('Play').hitTestable();
        expect(play, findsOneWidget);
        await press(ctx, kind, tester.getCenter(play));
        await ctx.settle();

        expect(ctx.platform.player.sessions, hasLength(1));
        await ctx.finish();
      });
    }

    testWidgets('one with a finger counts also right after a key', (tester) async {
      final ctx = await openHome(tester, phone: _tablet, rows: 1);
      await ctx.press([down]);
      await sendKey(tester, enterKey);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }

      await press(ctx, PointerDeviceKind.touch, tester.getCenter(find.text('Play').hitTestable()));
      await ctx.settle();

      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });
  });

  group('a finger that stays', () {
    /// What the device was asked to make felt.
    List<Object?> feel(WidgetTester tester) {
      final felt = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            felt.add(call.arguments);
          }
          return null;
        });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      return felt;
    }

    testWidgets('opens the menu with a buzz, and presses nothing when it is lifted', (tester) async {
      final felt = feel(tester);
      final ctx = await openHome(tester);

      final finger = await tester.startGesture(tester.getCenter(card.hitTestable().first));
      await ctx.settle(holdDelay * 2);
      expect((menu.evaluate().isEmpty, felt.length), (false, 1));
      await finger.up();
      await ctx.settle();

      expect(menu, findsWidgets);
      expect(page, findsNothing);
      await ctx.finish();
    });

    testWidgets('chooses nothing in that menu when it slides away over it', (tester) async {
      final ctx = await openHome(tester);
      final finger = await tester.startGesture(tester.getCenter(card.hitTestable().first));
      await ctx.settle(holdDelay * 2);
      final open = menu.evaluate().length;

      await finger.moveTo(tester.getCenter(menu.last));
      await tester.pump();
      await finger.up();
      await ctx.settle();

      expect(menu.evaluate().length, open);
      expect(page, findsNothing);
      await ctx.finish();
    });

    testWidgets('and slides away before that scrolls, and opens nothing', (tester) async {
      final felt = feel(tester);
      final ctx = await openHome(tester);
      final place = tester.getCenter(card.hitTestable().last);

      final finger = await tester.startGesture(place);
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 1; i <= 5; i++) {
        await finger.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await ctx.settle(holdDelay * 2);
      await finger.up();
      await ctx.settle();

      expect((menu.evaluate().length, page.evaluate().length, felt.length), (0, 0, 0));
      await ctx.finish();
    });

    testWidgets('a mouse holds nothing, and has its other button for that', (tester) async {
      final ctx = await openHome(tester, phone: null, window: _window);
      final mouse = TestMouse(ctx);
      final hand = await mouse.hold(tester.getCenter(film('Film 2').hitTestable().first));
      await ctx.settle(holdDelay * 2);
      expect(menu, findsNothing);
      await hand.release();
      expect(page, findsOneWidget);
      await ctx.back();

      await mouse.click(film('Film 2').hitTestable().first, button: kSecondaryButton);

      expect(menu, findsWidgets);
      await ctx.finish();
    });
  });
}
