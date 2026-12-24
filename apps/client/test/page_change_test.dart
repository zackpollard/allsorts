import 'package:client/app.dart';
import 'package:client/components/page_change.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);

void main() {
  Finder pageNamed(String name) => find.byKey(ValueKey(name));

  Offset placeOf(WidgetTester tester, String name) => tester.getTopLeft(pageNamed(name));

  double opacityOf(WidgetTester tester, String name) => tester
      .widgetList<FadeTransition>(find.ancestor(of: pageNamed(name), matching: find.byType(FadeTransition)))
      .fold(1, (whole, fade) => whole * fade.opacity.value);

  void push(WidgetTester tester, String name, {bool hasCorner = true, PageWay? way}) =>
      Navigator.of(tester.element(find.byType(HomeShell, skipOffstage: false)))
          .push(
            screenRoute<void>(
              ColoredBox(key: ValueKey(name), color: const Color(0xFF123456), child: const SizedBox.expand()),
              hasCorner: hasCorner,
              way: way,
            ),
          )
          .ignore();

  /// One page is there, and another is halfway in front of it.
  Future<TestContext> change(
    WidgetTester tester, {
    Size? phone = _phone,
    Size? window,
    bool hasCorner = true,
    PageWay? way,
  }) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: phone, window: window);
    push(tester, 'first');
    await ctx.settle();
    push(tester, 'second', hasCorner: hasCorner, way: way);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    return ctx;
  }

  Future<void> expectThere(TestContext ctx) async {
    await ctx.settle();
    expect(placeOf(ctx.tester, 'second'), Offset.zero);
    expect(opacityOf(ctx.tester, 'second'), 1);
    expect(pageNamed('first'), findsNothing);
    await ctx.finish();
  }

  testWidgets('under a finger a page comes from the side, and the one before gives way', (tester) async {
    final ctx = await change(tester);
    await ctx.shoot('page-change');

    final (first, second) = (placeOf(tester, 'first'), placeOf(tester, 'second'));
    expect(second.dx, inExclusiveRange(10, 200));
    expect(first.dx, inExclusiveRange(-100, -10));
    expect((first.dy, second.dy), (0, 0));
    expect(opacityOf(tester, 'second'), 1);
    await tester.pump(pageDuration - const Duration(milliseconds: 90));
    await expectThere(ctx);
  });

  testWidgets('it goes the same way back', (tester) async {
    final ctx = await change(tester);
    await ctx.settle();

    Navigator.of(tester.element(pageNamed('second'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(placeOf(tester, 'second').dx, inExclusiveRange(200, 390));
    expect(placeOf(tester, 'first').dx, inExclusiveRange(-60, 0));
    await tester.pump(pageDuration);
    expect(pageNamed('second'), findsNothing);
    expect(placeOf(tester, 'first'), Offset.zero);
    await ctx.finish();
  });

  testWidgets('from right to left everything is the other way round', (tester) async {
    final before = reading.value;
    addTearDown(() => reading.value = before);
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: _phone);
    reading.value = (
      language: const LanguageTag(language: 'ar'),
      local: before.local,
      texts: before.texts,
      is24Hour: before.is24Hour,
      dates: before.dates,
    );
    await ctx.settle();
    push(tester, 'first');
    await ctx.settle();
    push(tester, 'second');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    expect(placeOf(tester, 'second').dx, inExclusiveRange(-200, -10));
    expect(placeOf(tester, 'first').dx, inExclusiveRange(10, 100));
    await expectThere(ctx);
  });

  testWidgets('a page can come from below, and the one before stays', (tester) async {
    final ctx = await change(tester, hasCorner: false, way: PageWay.below);

    expect(placeOf(tester, 'second').dx, 0);
    expect(placeOf(tester, 'second').dy, inExclusiveRange(20, 420));
    expect(placeOf(tester, 'first'), Offset.zero);
    await expectThere(ctx);
  });

  testWidgets('what plays comes from below, and is pulled down', (tester) async {
    final ctx = TestContext(tester, songAnswers);
    await ctx.start(phone: _phone);
    double topOf() => tester.getTopLeft(find.byType(NowPlayingScreen)).dy;

    ctx.session.music.playAll([BaseItemDto(newSong(1))]).ignore();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(topOf(), greaterThan(50));
    await ctx.settle();
    expect(topOf(), 0);
    await ctx.fingers.throwAcross(const Offset(200, 60), const Offset(200, 300));
    await ctx.settle();

    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(ctx.session.player.isIdle, isFalse);
    await ctx.finish();
  });

  group('a page fades in at its place', () {
    Future<void> expectFade(TestContext ctx) async {
      expect(placeOf(ctx.tester, 'second'), Offset.zero);
      expect(placeOf(ctx.tester, 'first'), Offset.zero);
      expect(opacityOf(ctx.tester, 'second'), inExclusiveRange(0.1, 0.9));
      await expectThere(ctx);
    }

    testWidgets('when it fills the screen', (tester) async => expectFade(await change(tester, hasCorner: false)));

    testWidgets('on a TV', (tester) async => expectFade(await change(tester, phone: null)));

    testWidgets(
      'on a computer',
      (tester) async => expectFade(await change(tester, phone: null, window: const Size(1280, 800))),
    );

    testWidgets('for someone who wants less movement', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await expectFade(await change(tester));
    });
  });

  testWidgets('nothing moves without animations', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: _phone);

    push(tester, 'first');
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      expect(placeOf(tester, 'first'), Offset.zero);
      await tester.pump(const Duration(milliseconds: 1));
    }
    await ctx.finish();
  });
}
