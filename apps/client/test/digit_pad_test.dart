import 'dart:async';

import 'package:client/components/digit_pad.dart';
import 'package:client/icons.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/pin_screen.dart';
import 'package:client/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';
import 'test_mouse.dart';

void main() {
  String? entered;
  setUp(() => entered = null);

  /// Someone at a desk is asked for a PIN, which is 2580.
  Future<(TestContext, TestMouse)> ask(WidgetTester tester, {Size? window = const Size(1280, 800)}) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: window);
    unawaited(
      enterPin(
        tester.element(find.byType(HomeShell)),
        title: 'PIN for Zed',
        accepts: (pin) => pin == '2580',
      ).then((pin) => entered = pin),
    );
    await ctx.settle();
    return (ctx, TestMouse(ctx));
  }

  /// Someone at a desk chooses a PIN, and enters it once more.
  Future<(TestContext, TestMouse)> choose(WidgetTester tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: const Size(1280, 800));
    final home = tester.element(find.byType(HomeShell));
    unawaited(
      enterPin(home, title: 'Choose').then((_) => enterPin(home, title: 'Repeat')).then((pin) => entered = pin),
    );
    await ctx.settle();
    return (ctx, TestMouse(ctx));
  }

  Finder key(String digit) => find.descendant(of: find.byType(DigitPad), matching: find.text(digit));

  /// How many keys look as if the pointer were on them.
  int litOf(WidgetTester tester) => tester
      .widgetList<Container>(find.descendant(of: find.byType(DigitPad), matching: find.byType(Container)))
      .where((container) => (container.decoration! as BoxDecoration).color == Palette.focus)
      .length;

  testWidgets('a PIN can be entered with the mouse alone, also after a wrong one', (tester) async {
    final (ctx, mouse) = await ask(tester);
    for (final digit in ['1', '2', '3', '4']) {
      await mouse.click(key(digit));
    }
    expect(find.text("That's not the right PIN"), findsOneWidget);
    await ctx.shoot('pin_pad_wrong');

    await mouse.click(key('2'));
    await mouse.click(key('4'));
    await mouse.click(find.byIcon(AppIcons.erase));
    for (final digit in ['5', '8', '0']) {
      await mouse.click(key(digit));
    }

    expect(entered, '2580');
    await ctx.finish();
  });

  testWidgets('digits from the mouse and from the keyboard come in the order they were given', (tester) async {
    final (ctx, mouse) = await ask(tester);

    await mouse.click(key('2'));
    await ctx.type('5');
    await mouse.click(key('8'));
    await ctx.type('0');

    expect(entered, '2580');
    await ctx.finish();
  });

  testWidgets('nothing tells which digit it was, neither after a click nor while someone types', (tester) async {
    final (ctx, mouse) = await ask(tester);
    await mouse.pointAt(key('2'));
    expect(litOf(tester), 1);

    await mouse.press();
    expect(litOf(tester), 0);
    await mouse.pointAt(key('5'));
    expect(litOf(tester), 1);
    await ctx.type('5');

    expect(litOf(tester), 0);
    expect(find.byType(PinScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the last digit stays dark on the page that comes next, also under a hand that shakes', (tester) async {
    final (ctx, mouse) = await choose(tester);
    for (final digit in ['2', '5', '8', '9']) {
      await mouse.click(key(digit));
      expect(litOf(tester), 0);
      await mouse.moveTo(mouse.place + const Offset(2, 1));
      expect(litOf(tester), 0);
    }
    expect(find.text('Repeat'), findsOneWidget);
    await ctx.shoot('pin_pad_repeat');

    await mouse.pointAt(key('8'));

    expect(litOf(tester), 1);
    await ctx.finish();
  });

  testWidgets('a PIN that is chosen can be repeated as quickly as it was clicked', (tester) async {
    final (ctx, mouse) = await choose(tester);
    await mouse.pointAt(key('1'));

    for (var i = 0; i < 2 * 4; i++) {
      await tester.tapAt(tester.getCenter(key('1').last), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await ctx.settle();

    expect(entered, '1111');
    await ctx.finish();
  });

  testWidgets('a TV has keys for the remote instead', (tester) async {
    final (ctx, _) = await ask(tester, window: null);

    expect(find.byType(DigitPad), findsNothing);
    await ctx.finish();
  });

  group('in a hand', () {
    const upright = EdgeInsets.only(top: 47, bottom: 34);
    const lying = EdgeInsets.only(left: 59, right: 59, bottom: 21);

    /// Asks for the PIN 2580 on a phone.
    Future<TestContext> askOnPhone(
      WidgetTester tester, {
      Size phone = const Size(390, 844),
      EdgeInsets edges = upright,
      double textScale = 1,
      String title = 'PIN for Zed',
    }) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: phone, edges: edges, textScale: textScale);
      final home = tester.element(find.byType(HomeShell));
      unawaited(enterPin(home, title: title, accepts: (pin) => pin == '2580').then((pin) => entered = pin));
      await ctx.settle();
      return ctx;
    }

    Future<void> tap(TestContext ctx, String digits) async {
      for (final digit in digits.split('')) {
        await ctx.fingers.tap(ctx.tester.getCenter(key(digit)));
        await ctx.settle();
      }
    }

    for (final (name, phone, edges, textScale) in [
      ('upright', const Size(390, 844), upright, 1.0),
      ('small', const Size(360, 640), upright, 1.0),
      ('on its side', const Size(844, 390), lying, 1.0),
      ('with the largest texts', const Size(390, 844), upright, 2.0),
      ('with the largest texts, on its side', const Size(844, 390), lying, 2.0),
    ]) {
      testWidgets('all keys are in sight, and as large as those for a channel: $name', (tester) async {
        final ctx = await askOnPhone(tester, phone: phone, edges: edges, textScale: textScale);

        final pad = tester.getRect(find.byType(DigitPad));
        expect(pad.top, greaterThan(edges.top));
        expect(pad.bottom, lessThanOrEqualTo(phone.height - edges.bottom));
        expect(pad.right, lessThanOrEqualTo(phone.width - edges.right));
        if (textScale == 1) {
          expect(tester.widget<DigitPad>(find.byType(DigitPad)).keySize.height, DigitPad.bestKey);
        }
        expectTargets(tester);
        await tap(ctx, '1234');
        expect(find.text("That's not the right PIN"), findsOneWidget);
        await tap(ctx, '2580');

        expect(entered, '2580');
        await ctx.finish();
      });
    }

    for (final textScale in [1.3, 2.0]) {
      testWidgets('all keys are in sight below a long name, with texts of $textScale', (tester) async {
        final ctx = await askOnPhone(
          tester,
          phone: const Size(360, 640),
          textScale: textScale,
          title: 'PIN for Alexandra-Marie',
        );

        expect(tester.getRect(find.byType(DigitPad)).bottom, lessThanOrEqualTo(640 - upright.bottom));
        expectTargets(tester);
        await ctx.finish();
      });
    }

    testWidgets('what was typed stays when the phone is turned', (tester) async {
      final ctx = await askOnPhone(tester);
      await tap(ctx, '25');

      tester.view.physicalSize = const Size(844, 390);
      await ctx.settle();
      await tap(ctx, '80');

      expect(entered, '2580');
      await ctx.finish();
    });
  });
}
