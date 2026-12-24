import 'dart:async';
import 'dart:ui' show GestureSettings;

import 'package:client/app.dart';
import 'package:client/components/desk_field.dart';
import 'package:client/components/line_mouse.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/page_change.dart';
import 'package:client/components/way_back.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/live_tv/guide_mouse.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _phone = Size(390, 844);

/// At the edge, at half the height.
const _edge = Offset(8, 400);
const _middle = Offset(200, 400);
const _step = Duration(milliseconds: 40);

void main() {
  Finder pageNamed(String name) => find.byKey(ValueKey(name));
  final page = pageNamed('page');
  final sign = find.descendant(of: find.byType(Opacity), matching: find.byType(BackSign));

  Offset placeOf(WidgetTester tester) => tester.getTopLeft(page);

  NavigatorState navigatorOf(WidgetTester tester) =>
      Navigator.of(tester.element(find.byType(HomeShell, skipOffstage: false)));

  void push(WidgetTester tester, Widget child, {bool hasCorner = true, PageWay? way}) => navigatorOf(tester)
      .push(
        screenRoute<void>(
          ColoredBox(
            key: const ValueKey('page'),
            color: const Color(0xFF123456),
            child: SizedBox.expand(child: child),
          ),
          hasCorner: hasCorner,
          way: way,
        ),
      )
      .ignore();

  void speak(String language) {
    final before = reading.value;
    addTearDown(() => reading.value = before);
    reading.value = (
      language: LanguageTag(language: language),
      local: before.local,
      texts: before.texts,
      is24Hour: before.is24Hour,
      dates: before.dates,
    );
  }

  /// A page is in front of the first one.
  Future<TestContext> open(
    WidgetTester tester, {
    Size? phone = _phone,
    Size? window,
    Widget child = const SizedBox(),
    bool hasCorner = true,
    PageWay? way,
    BackAtStart backAtStart = BackAtStart.nothing,
    String language = 'en',
  }) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: phone, window: window);
    ctx.platform.backAtStart = backAtStart;
    speak(language);
    await ctx.settle();
    push(tester, child, hasCorner: hasCorner, way: way);
    await ctx.settle();
    return ctx;
  }

  /// Until everything that was let go of has come to rest, and what the app tells itself has arrived.
  Future<void> rest(TestContext ctx) async {
    await ctx.settleMessages();
    await ctx.settle();
  }

  Future<void> expectBack(TestContext ctx) async {
    await rest(ctx);
    expect(page, findsNothing);
    expect(sign, findsNothing);
    expect(ctx.tester.getTopLeft(find.byType(HomeShell)), Offset.zero);
    await ctx.finish();
  }

  Future<void> expectStays(TestContext ctx) async {
    await rest(ctx);
    expect(placeOf(ctx.tester), Offset.zero);
    expect(sign, findsNothing);
    expect(find.byType(HomeShell), findsNothing);
    await ctx.finish();
  }

  /// Rests there, and stays on the glass.
  Future<TestGesture> pull(WidgetTester tester, Offset from, Offset to) async {
    final finger = await tester.startGesture(from);
    for (var i = 1; i <= 5; i++) {
      await finger.moveTo(Offset.lerp(from, to, i / 5)!, timeStamp: _step * i);
      await tester.pump(_step);
    }
    await tester.pump(const Duration(milliseconds: 200));
    return finger;
  }

  /// By one step after the other, and lets go at rest.
  Future<void> move(WidgetTester tester, Offset from, List<Offset> steps) async {
    final finger = await tester.startGesture(from);
    for (final (index, step) in steps.indexed) {
      await finger.moveBy(step, timeStamp: _step * (index + 1));
      await tester.pump(_step);
    }
    await tester.pump(const Duration(milliseconds: 200));
    await finger.up(timeStamp: _step * (steps.length + 5));
  }

  Widget newLine(VoidCallback onMove) => LineMouse(
    describe: (_, spot) => (share: spot.share, child: const SizedBox()),
    onHold: (_) => onMove(),
    onDrop: () {},
    onCancel: () {},
    child: const SizedBox(width: 300, height: 48),
  );

  Widget newGuide(ValueChanged<String> tell) => GuideHand(
    onPoint: (_, {isClick = false}) => true,
    onPress: () => tell('press'),
    onHold: () => tell('hold'),
    onPull: (_) => tell('pull'),
    onLetGo: (_) => tell('let go'),
    onThrow: (_) => tell('throw'),
    onCatch: () => false,
    child: const SizedBox.expand(),
  );

  group('a page that is pulled at the edge', () {
    testWidgets('follows the finger, over the page below it', (tester) async {
      final ctx = await open(tester);

      final finger = await pull(tester, _edge, const Offset(200, 420));
      final place = placeOf(tester);
      expect(place.dx, inInclusiveRange(150, 192));
      expect(place.dy, 0);
      expect(tester.getTopLeft(find.byType(HomeShell)).dx, inExclusiveRange(-98, 0));
      await ctx.shoot('pull-back');
      await finger.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(placeOf(tester).dx, moreOrLessEquals(place.dx + 50));

      await finger.up();
      await expectBack(ctx);
    });

    for (final (name, to, isBack) in [
      ('goes when it is past a third', const Offset(180, 400), true),
      ('comes back when it is not', const Offset(110, 400), false),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await open(tester);

        await ctx.fingers.pull(_edge, to);

        await (isBack ? expectBack : expectStays)(ctx);
      });
    }

    testWidgets('goes with a short quick pull', (tester) async {
      final ctx = await open(tester);

      await ctx.fingers.throwAcross(_edge, const Offset(100, 400));

      await expectBack(ctx);
    });

    testWidgets('comes back when the finger turns round', (tester) async {
      final ctx = await open(tester);
      final finger = await pull(tester, _edge, const Offset(300, 400));

      for (var i = 1; i <= 5; i++) {
        await finger.moveBy(const Offset(-16, 0), timeStamp: Duration(milliseconds: 400 + 8 * i));
      }
      await finger.up(timeStamp: const Duration(milliseconds: 444));

      await expectStays(ctx);
    });

    testWidgets('comes back when the system takes the finger away', (tester) async {
      final ctx = await open(tester);
      final finger = await pull(tester, _edge, const Offset(300, 400));

      await finger.cancel();

      await expectStays(ctx);
    });

    testWidgets('does not mind a second finger', (tester) async {
      var taps = 0;
      final ctx = await open(
        tester,
        child: GestureDetector(onTap: () => taps++, behavior: HitTestBehavior.opaque),
      );
      final finger = await pull(tester, _edge, const Offset(100, 400));
      final place = placeOf(tester);

      await ctx.fingers.tap(const Offset(300, 700));
      await ctx.fingers.pull(const Offset(12, 700), const Offset(300, 700));

      expect(placeOf(tester), place);
      expect(taps, 0);
      await finger.up();
      await expectStays(ctx);
    });

    testWidgets('is whole when the device is turned meanwhile', (tester) async {
      final ctx = await open(tester);
      final finger = await pull(tester, _edge, const Offset(100, 400));

      tester.view.physicalSize = _phone.flipped;
      await tester.pump();
      await finger.up();

      await expectStays(ctx);
    });

    testWidgets('comes back when something was begun on it meanwhile', (tester) async {
      final hasBegun = ValueNotifier(false);
      addTearDown(hasBegun.dispose);
      final ctx = await open(
        tester,
        child: ValueListenableBuilder(
          valueListenable: hasBegun,
          builder: (_, isKept, _) => PopScope(canPop: !isKept, child: const SizedBox()),
        ),
      );
      final finger = await pull(tester, _edge, const Offset(300, 400));

      hasBegun.value = true;
      await tester.pump();
      await finger.up();

      await expectStays(ctx);
    });

    testWidgets('ends nothing when another page has come meanwhile, and is whole behind it', (tester) async {
      final ctx = await open(tester);
      final finger = await pull(tester, _edge, const Offset(300, 400));

      navigatorOf(tester).push(screenRoute<void>(const Text('Another'))).ignore();
      await ctx.settle();
      await finger.moveBy(const Offset(40, 0));
      await finger.up();
      await rest(ctx);
      expect(find.text('Another'), findsOneWidget);
      navigatorOf(tester).pop();

      await expectStays(ctx);
    });

    testWidgets('breaks nothing when another language starts all pages over', (tester) async {
      final ctx = await open(tester);
      final finger = await pull(tester, _edge, const Offset(300, 400));

      speak('da');
      await ctx.settle();
      await finger.moveBy(const Offset(40, 0));
      await finger.up();

      await expectBack(ctx);
    });

    testWidgets('keeps what was typed when it comes back', (tester) async {
      final text = TextEditingController();
      addTearDown(text.dispose);
      final ctx = await open(
        tester,
        child: Center(
          child: DeskField(controller: text, label: 'Name'),
        ),
      );
      await tester.enterText(find.byType(EditableText), 'Ada');
      final focus = FocusManager.instance.primaryFocus;

      await ctx.fingers.pull(_edge, const Offset(100, 400));
      await rest(ctx);

      expect(text.text, 'Ada');
      expect(FocusManager.instance.primaryFocus, focus);
      await expectStays(ctx);
    });
  });

  group('at the edge', () {
    for (final way in PageWay.values) {
      testWidgets('a line has the finger that comes down on it, on a page with the way ${way.name}', (tester) async {
        var moves = 0;
        final ctx = await open(
          tester,
          way: way,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(padding: const EdgeInsets.only(left: 16), child: newLine(() => moves++)),
          ),
        );

        final finger = await pull(tester, const Offset(22, 422), const Offset(222, 422));

        expect(moves, greaterThan(3));
        expect(placeOf(tester), Offset.zero);
        expect(sign, findsNothing);
        await finger.up();
        await expectStays(ctx);
      });
    }

    for (final (name, hasCorner) in [('a page that follows', true), ('a page that stays', false)]) {
      testWidgets('the guide has nothing of a finger that pulls $name', (tester) async {
        final told = <String>[];
        final ctx = await open(tester, hasCorner: hasCorner, child: newGuide(told.add));

        await move(tester, const Offset(18, 400), [
          for (var i = 0; i < 5; i++) const Offset(18, -14),
          // Too early.
          const Offset(-60, 0),
        ]);
        await rest(ctx);

        expect(told, isEmpty);
        expect(placeOf(tester), Offset.zero);
        await ctx.fingers.pull(_middle, const Offset(200, 200));
        expect(told.toSet(), {'pull', 'throw'}, reason: 'The next one is its own again');
        await expectStays(ctx);
      });
    }

    testWidgets('the guide is not pressed by a finger that pulled the page only a little', (tester) async {
      tester.view.gestureSettings = const GestureSettings(physicalTouchSlop: 8);
      addTearDown(tester.view.resetGestureSettings);
      final told = <String>[];
      final ctx = await open(tester, child: newGuide(told.add));

      await move(tester, const Offset(18, 400), const [Offset(6, 0), Offset(6, 0)]);

      expect(told, isEmpty);
      await expectStays(ctx);
    });

    testWidgets('the guide scrolls up and down', (tester) async {
      final told = <String>[];
      final ctx = await open(tester, child: newGuide(told.add));

      await move(tester, const Offset(18, 400), [for (var i = 0; i < 8; i++) const Offset(4, -14)]);

      expect(told.toSet(), {'pull', 'throw'});
      await expectStays(ctx);
    });
  });

  testWidgets('a page is pulled down where it came from below, and not by its side', (tester) async {
    final ctx = await open(tester, hasCorner: false, way: PageWay.below);

    final finger = await pull(tester, _edge, const Offset(200, 420));
    expect(placeOf(tester), Offset.zero);
    expect(sign, findsOneWidget);
    await finger.moveTo(_edge);
    await finger.up();
    await rest(ctx);
    final other = await pull(tester, _middle, const Offset(210, 760));
    expect(placeOf(tester).dx, 0);
    expect(placeOf(tester).dy, inInclusiveRange(280, 360));
    await other.up();

    await expectBack(ctx);
  });

  group('what cannot follow stays, with a sign,', () {
    for (final (name, to, isBack) in [
      ('and goes when it is lit', const Offset(180, 400), true),
      ('and stays when it is not', const Offset(80, 400), false),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await open(tester, hasCorner: false);

        final finger = await pull(tester, _edge, to);
        await ctx.shoot('pull-back-sign');
        expect(placeOf(tester), Offset.zero);
        expect(tester.widget<BackSign>(sign).isOn, isBack);
        expect(tester.getCenter(sign).dy, to.dy);
        await finger.up();

        await (isBack ? expectBack : expectStays)(ctx);
      });
    }

    testWidgets('for someone who wants less movement', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final ctx = await open(tester);

      final finger = await pull(tester, _edge, const Offset(200, 420));
      expect(placeOf(tester), Offset.zero);
      expect(sign, findsOneWidget);
      await finger.up();

      await expectBack(ctx);
    });

    testWidgets('and a page on which something was begun is asked', (tester) async {
      var asked = 0;
      final ctx = await open(
        tester,
        child: PopScope(canPop: false, onPopInvokedWithResult: (_, _) => asked++, child: const SizedBox()),
      );

      await ctx.fingers.pull(_edge, const Offset(300, 400));
      await rest(ctx);

      expect(asked, 1);
      await expectStays(ctx);
    });

    testWidgets('and a menu goes before the page below it', (tester) async {
      final ctx = await open(tester);
      showPanel<void>(tester.element(page), title: 'Menu', builder: (_) => const SizedBox()).ignore();
      await ctx.settle();

      final finger = await pull(tester, _edge, const Offset(300, 400));
      expect(placeOf(tester), Offset.zero);
      await finger.up();
      await rest(ctx);

      expect(find.text('Menu'), findsNothing);
      await expectStays(ctx);
    });
  });

  group('nothing is pulled', () {
    testWidgets('by a finger that only touches the edge', (tester) async {
      var taps = 0;
      final ctx = await open(
        tester,
        child: GestureDetector(onTap: () => taps++, behavior: HitTestBehavior.opaque),
      );

      await ctx.fingers.tap(_edge);

      expect(taps, 1);
      await expectStays(ctx);
    });

    testWidgets('on the first page', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: _phone);

      final finger = await pull(tester, _edge, const Offset(300, 400));
      expect(sign, findsNothing);
      await finger.up();
      await rest(ctx);

      expect(tester.getTopLeft(find.byType(HomeShell)), Offset.zero);
      expect(ctx.platform.exits, 0);
      await ctx.finish();
    });

    testWidgets('where the system watches the edge', (tester) async {
      final ctx = await open(tester, backAtStart: BackAtStart.closes);
      tester.view.systemGestureInsets = const FakeViewPadding(left: 30, right: 30);
      await tester.pump();

      await ctx.fingers.pull(_edge, const Offset(300, 400));

      await expectStays(ctx);
    });

    testWidgets('by a mouse', (tester) async {
      final ctx = await open(tester, phone: null, window: const Size(1280, 800));

      final mouse = await tester.startGesture(_edge, kind: PointerDeviceKind.mouse);
      for (var i = 0; i < 10; i++) {
        await mouse.moveBy(const Offset(40, 0));
      }
      await mouse.up();

      await expectStays(ctx);
    });
  });

  group('from its middle', () {
    testWidgets('a page is pulled where the system has no way back', (tester) async {
      final ctx = await open(tester);

      final finger = await pull(tester, _middle, const Offset(380, 420));
      expect(placeOf(tester).dx, inInclusiveRange(130, 180));
      await finger.up();

      await expectBack(ctx);
    });

    testWidgets('it is not where the system has one', (tester) async {
      final ctx = await open(tester, backAtStart: BackAtStart.closes);

      await ctx.fingers.pull(_middle, const Offset(380, 420));

      await expectStays(ctx);
    });

    testWidgets('a row has the movement for itself', (tester) async {
      final row = ScrollController(initialScrollOffset: 500);
      addTearDown(row.dispose);
      final ctx = await open(
        tester,
        child: ListView(controller: row, scrollDirection: Axis.horizontal, children: const [SizedBox(width: 2000)]),
      );

      await ctx.fingers.pull(_middle, const Offset(380, 420));

      expect(row.offset, lessThan(400));
      await expectStays(ctx);
    });

    for (final (name, build) in <(String, Widget Function(VoidCallback onMove))>[
      ('a line', newLine),
      ('the guide', (onMove) => newGuide((_) => onMove())),
    ]) {
      testWidgets('$name has the movement for itself', (tester) async {
        var moves = 0;
        for (final way in PageWay.values) {
          final ctx = await open(
            tester,
            way: way,
            child: Center(child: build(() => moves++)),
          );

          await pull(tester, _middle, const Offset(340, 422));
          final place = placeOf(tester);

          expect(place, Offset.zero, reason: way.name);
          expect(moves, greaterThan(3));
          await expectStays(ctx);
        }
      });
    }

    for (final (name, language, towards) in [
      ('to the left', 'en', -1.0),
      ('to the right, where that leads on,', 'ar', 1.0),
    ]) {
      testWidgets('a list scrolls for a finger that begins a little $name', (tester) async {
        final list = ScrollController();
        addTearDown(list.dispose);
        final ctx = await open(
          tester,
          language: language,
          child: ListView(controller: list, children: const [SizedBox(height: 4000)]),
        );

        await move(tester, _middle, [
          Offset(10 * towards, -7),
          Offset(10 * towards, -9),
          for (var i = 0; i < 20; i++) Offset(towards, -15),
        ]);

        expect(list.offset, greaterThan(280));
        await expectStays(ctx);
      });
    }

    testWidgets('a row scrolls for a finger that begins a little upwards, on a page from below', (tester) async {
      final row = ScrollController();
      addTearDown(row.dispose);
      final ctx = await open(
        tester,
        hasCorner: false,
        way: PageWay.below,
        child: ListView(controller: row, scrollDirection: Axis.horizontal, children: const [SizedBox(width: 4000)]),
      );

      await move(tester, const Offset(380, 400), [
        const Offset(-7, -10),
        const Offset(-9, -10),
        for (var i = 0; i < 20; i++) const Offset(-15, -1),
      ]);

      expect(row.offset, greaterThan(280));
      await expectStays(ctx);
    });

    testWidgets('a page is pulled to the left where people read from the right', (tester) async {
      final ctx = await open(tester, language: 'ar');

      final finger = await pull(tester, _middle, const Offset(20, 420));
      expect(placeOf(tester).dx, inInclusiveRange(-180, -130));
      await finger.up();

      await expectBack(ctx);
    });

    testWidgets('a page that fills the screen has it as well', (tester) async {
      final ctx = await open(tester, hasCorner: false);

      final finger = await pull(tester, _middle, const Offset(380, 420));
      expect(sign, findsNothing);
      await finger.up();

      await expectStays(ctx);
    });
  });

  group('Android tells', () {
    Future<Object?> tell(WidgetTester tester, String step, [double? progress, List<double>? place]) async {
      const codec = StandardMethodCodec();
      final answer = Completer<Object?>();
      final event = {
        'touchOffset': place ?? [4.0, 400.0],
        'progress': progress,
        'swipeEdge': 0,
      };
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.backGesture.name,
        codec.encodeMethodCall(MethodCall(step, progress == null ? null : event)),
        (reply) => answer.complete(codec.decodeEnvelope(reply!)),
      );
      await tester.pump();
      return answer.future;
    }

    Future<Object?> start(WidgetTester tester) => tell(tester, 'startBackGesture', 0);
    Future<void> update(WidgetTester tester, double progress) => tell(tester, 'updateBackGestureProgress', progress);
    Future<void> commit(WidgetTester tester) => tell(tester, 'commitBackGesture');
    Future<void> cancel(WidgetTester tester) => tell(tester, 'cancelBackGesture');

    testWidgets('how far it is, and the page follows and goes', (tester) async {
      final ctx = await open(tester);

      expect(await start(tester), isTrue);
      await update(tester, 0.4);
      expect(placeOf(tester).dx, moreOrLessEquals(0.4 * _phone.width));
      expect(find.byType(HomeShell), findsOneWidget);
      await update(tester, 0.2);
      expect(placeOf(tester).dx, moreOrLessEquals(0.2 * _phone.width));
      await commit(tester);

      await expectBack(ctx);
    });

    testWidgets('that nothing comes of it', (tester) async {
      final ctx = await open(tester);

      await start(tester);
      await update(tester, 0.6);
      await cancel(tester);
      await commit(tester);

      await expectStays(ctx);
    });

    testWidgets('it in any order, and no page stays half open', (tester) async {
      final ctx = await open(tester);

      await update(tester, 0.5);
      expect(placeOf(tester), Offset.zero);
      await cancel(tester);
      await start(tester);
      await update(tester, 0.5);
      await start(tester);
      expect(placeOf(tester).dx, moreOrLessEquals(0.5 * _phone.width), reason: 'It comes back from there');
      await update(tester, 0.7);
      await rest(ctx);
      expect(placeOf(tester), Offset.zero);
      await commit(tester);

      await expectBack(ctx);
    });

    testWidgets('of a button, which goes back at once', (tester) async {
      final ctx = await open(tester);

      expect(await tell(tester, 'startBackGesture', 0, [0, 0]), isFalse);
      await commit(tester);

      await expectBack(ctx);
    });

    testWidgets('of the first page, which does not follow', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: _phone);

      expect(await start(tester), isFalse);
      await ctx.finish();
    });

    testWidgets('of a page that wants to be asked, which does not follow', (tester) async {
      var asked = 0;
      final ctx = await open(
        tester,
        child: PopScope(canPop: false, onPopInvokedWithResult: (_, _) => asked++, child: const SizedBox()),
      );

      expect(await start(tester), isFalse);
      await update(tester, 0.5);
      expect(placeOf(tester), Offset.zero);
      await commit(tester);
      await rest(ctx);

      expect(asked, 1);
      await expectStays(ctx);
    });

    testWidgets('it while a finger pulls already, which goes on', (tester) async {
      final ctx = await open(tester);
      final finger = await pull(tester, _edge, const Offset(100, 400));
      final place = placeOf(tester);

      expect(await start(tester), isFalse);
      await update(tester, 0.9);
      expect(placeOf(tester), place);
      await finger.up();

      await expectStays(ctx);
    });
  });
}
