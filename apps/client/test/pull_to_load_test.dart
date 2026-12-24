import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/pull_to_load.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_rows_test.dart' show newLibraries;

const _phone = Size(390, 844);
const _window = Size(1280, 800);
const _from = Offset(200, 400);
const _far = Offset(0, 220);
const _short = Offset(0, 90);

void main() {
  final sign = find.byIcon(AppIcons.refresh);

  /// The library of films, which has as many as [count] says each time someone asks.
  Future<TestContext> openFilms(WidgetTester tester, int Function() count, {Size? phone = _phone, Size? window}) async {
    final ctx = TestContext(tester, {
      'GET /Items': (ApiRequest request) => newPage([for (var i = 0; i < count(); i++) newFilm(i)]),
    });
    await ctx.start(phone: phone, window: window);
    await ctx.press([up, right, select]);
    return ctx;
  }

  int asked(TestContext ctx, [String path = '/Items']) => ctx.server.to(path).length;

  group('a finger that pulls a list down', () {
    testWidgets('loads it again, and says so for as long as that takes', (tester) async {
      var count = 60;
      Completer<void>? held;
      final ctx = await openFilms(tester, () => count);
      ctx.server.answers['GET /Items'] = (ApiRequest request) async {
        await held?.future;
        return newPage([for (var i = 0; i < count; i++) newFilm(i)]);
      };
      final before = asked(ctx);

      held = Completer();
      count = 2;
      await ctx.fingers.pull(_from, _from + _far);
      await tester.pump(const Duration(milliseconds: 500));
      expect((asked(ctx), sign.hitTestable().evaluate().length), (before + 1, 0));
      expect(sign, findsOneWidget);
      expect(find.text('Film 5'), findsWidgets);
      held.complete();
      await ctx.settle();

      expect(sign, findsNothing);
      expect(find.byType(ItemCard), findsNWidgets(2));
      await ctx.finish();
    });

    testWidgets('does nothing when it was not far', (tester) async {
      final ctx = await openFilms(tester, () => 60);
      final before = asked(ctx);

      await ctx.fingers.pull(_from, _from + _short);
      await ctx.settle();

      expect((asked(ctx), sign.evaluate().length), (before, 0));
      await ctx.finish();
    });

    testWidgets('does nothing when it goes back up first', (tester) async {
      final ctx = await openFilms(tester, () => 60);
      final before = asked(ctx);

      final finger = await tester.startGesture(_from);
      for (final way in [_far, -_far]) {
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(way / 10);
          await tester.pump(const Duration(milliseconds: 40));
        }
      }
      await finger.up();
      await ctx.settle();

      expect((asked(ctx), sign.evaluate().length), (before, 0));
      await ctx.finish();
    });

    testWidgets('only scrolls it when it was not at its top', (tester) async {
      final ctx = await openFilms(tester, () => 60);
      await ctx.fingers.pull(_from + const Offset(0, 200), _from + const Offset(0, 100));
      await ctx.settle();
      final before = asked(ctx);

      await ctx.fingers.pull(_from, _from + _far * 1.5);
      await ctx.settle();

      expect((asked(ctx), sign.evaluate().length), (before, 0));
      await ctx.finish();
    });

    testWidgets('works where there is too little to scroll', (tester) async {
      var count = 1;
      final ctx = await openFilms(tester, () => count);

      count = 3;
      await ctx.fingers.pull(_from, _from + _far);
      await ctx.settle();

      expect(find.byType(ItemCard), findsNWidgets(3));
      await ctx.finish();
    });

    testWidgets('hears when that did not work, and what was there stays', (tester) async {
      final ctx = await openFilms(tester, () => 60);

      ctx.server.answers['GET /Items'] = 500;
      await ctx.fingers.pull(_from, _from + _far);
      await tester.pump(const Duration(milliseconds: 500));

      expect(ctx.services.toasts.shown.value.single.text, t('error_unexpected'));
      expect(find.text('Film 5'), findsWidgets);
      await ctx.settle();
      await ctx.finish();
    });

    testWidgets('loads a page of details again', (tester) async {
      final ctx = TestContext(tester, newLibraries(1));
      await ctx.start(phone: _phone);
      await ctx.press([select]);
      final before = asked(ctx, '/Items/m1');

      await ctx.fingers.pull(_from, _from + _far);
      await ctx.settle();

      expect(asked(ctx, '/Items/m1'), before + 1);
      await ctx.finish();
    });

    testWidgets('loads the rows at home again, once', (tester) async {
      final ctx = TestContext(tester, newLibraries(4));
      await ctx.start(phone: _phone);
      final before = asked(ctx, '/Items/Latest');

      await ctx.fingers.pull(_from, _from + _far);
      await ctx.settle();

      expect(asked(ctx, '/Items/Latest'), before + 4);
      expect(asked(ctx, '/UserViews'), 1);
      await ctx.finish();
    });
  });

  testWidgets('a list that gives way at its top loads again too', (tester) async {
    final ctx = await openFilms(tester, () => 60);
    final before = asked(ctx);

    await ctx.fingers.pull(_from, _from + _far);
    await ctx.settle();

    expect((asked(ctx), sign.evaluate().length), (before + 1, 0));
    await ctx.finish();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a touchpad loads nothing', (tester) async {
    final ctx = await openFilms(tester, () => 60, phone: null, window: _window);
    final before = asked(ctx);

    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(_from);
    for (var i = 1; i <= 10; i++) {
      await pad.panZoomUpdate(_from, pan: _far * (i / 10));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await pad.panZoomEnd();
    await ctx.settle();

    expect((asked(ctx), sign.evaluate().length), (before, 0));
    await ctx.finish();
  });

  testWidgets('a menu in front of the page loads nothing', (tester) async {
    final ctx = await openFilms(tester, () => 60);
    await ctx.fingers.hold(tester.getCenter(find.byType(ItemCard).first));
    await ctx.settle();
    final before = asked(ctx);

    await ctx.fingers.pull(tester.getCenter(find.byType(OptionRow).first), const Offset(200, 800));
    await ctx.settle();

    expect(asked(ctx), before);
    await ctx.finish();
  });

  testWidgets('a TV has nothing to pull', (tester) async {
    final ctx = await openFilms(tester, () => 60, phone: null);
    final pulled = find.byType(PullToLoad);
    expect(pulled, findsWidgets);
    expect(find.descendant(of: pulled.last, matching: find.byIcon(AppIcons.refresh)), findsNothing);
    expect(find.descendant(of: pulled.last, matching: find.byType(ScrollConfiguration)), findsNothing);
    await ctx.finish();
  });
}
