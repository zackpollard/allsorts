import 'package:client/app.dart';
import 'package:client/components/backdrop.dart';
import 'package:client/components/edges.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/room.dart';
import 'package:client/components/way_back.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/home_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _phone = Size(390, 844);
const _upright = EdgeInsets.only(top: 47, bottom: 34);
const _lying = EdgeInsets.only(left: 59, right: 59, bottom: 21);

void main() {
  final arrow = find.byType(BackArrow);

  void push(TestContext ctx, Widget page, {bool hasCorner = true}) => Navigator.of(
    ctx.tester.element(find.byType(HomeShell, skipOffstage: false)),
  ).push(screenRoute<void>(page, hasCorner: hasCorner)).ignore();

  Future<TestContext> open(
    WidgetTester tester, {
    Size? phone,
    Size? window,
    EdgeInsets edges = EdgeInsets.zero,
    Widget page = const Placeholder(),
    bool hasCorner = true,
    Rect? buttons,
  }) async {
    final ctx = TestContext(tester, const {});
    ctx.platform.windowButtons.value = buttons;
    await ctx.start(phone: phone, window: window, edges: edges);
    push(ctx, page, hasCorner: hasCorner);
    await ctx.settle();
    return ctx;
  }

  group('the arrow has its place', () {
    const pad = Size(1180, 820);
    const buttons = Rect.fromLTWH(0, 0, 96, 32);
    for (final (name, phone, window, edges, hasCorner, place) in [
      ('on a phone', _phone, null, _upright, true, const Rect.fromLTWH(8, 53, 48, 48)),
      ('over a video on a phone', _phone, null, _upright, false, const Rect.fromLTWH(8, 53, 48, 48)),
      ('on a phone on its side', _phone.flipped, null, _lying, true, const Rect.fromLTWH(73, 10, 48, 48)),
      (
        'on a small one on its side',
        const Size(640, 360),
        null,
        EdgeInsets.zero,
        true,
        const Rect.fromLTWH(8, 6, 48, 48),
      ),
      ('on a tablet', const Size(820, 1180), null, _upright, true, const Rect.fromLTWH(19, 53, 48, 48)),
      ('beside the page of a large tablet', pad, null, EdgeInsets.zero, true, const Rect.fromLTWH(4, 23, 48, 48)),
      ('in a narrow window', null, const Size(480, 700), EdgeInsets.zero, true, const Rect.fromLTWH(8, 6, 40, 40)),
      ('in a wide window', null, const Size(1280, 800), EdgeInsets.zero, true, const Rect.fromLTWH(8, 27, 40, 40)),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await open(tester, phone: phone, window: window, edges: edges, hasCorner: hasCorner);

        expect(tester.getRect(arrow), place);
        await ctx.finish();
      });
    }

    testWidgets('below the buttons of the window', (tester) async {
      final ctx = await open(tester, phone: const Size(820, 1180), buttons: buttons);
      expect(tester.getRect(arrow).top, buttons.bottom + Room.lineTop);

      ctx.platform.windowButtons.value = null;
      await ctx.settle();

      expect(tester.getRect(arrow).top, Room.lineTop);
      await ctx.finish();
    });
  });

  testWidgets('a page has one arrow, and the first page and those of a TV have none', (tester) async {
    final ctx = await open(tester, phone: _phone);
    push(ctx, const Placeholder());
    await ctx.settle();
    expect(arrow, findsOneWidget);
    for (final count in [1, 0]) {
      await ctx.fingers.tap(tester.getCenter(arrow));
      await ctx.settleMessages();
      await ctx.settle();
      expect(arrow, findsNWidgets(count));
    }
    await ctx.finish();

    final tv = await open(tester);
    expect(arrow, findsNothing);
    await tv.finish();
  });

  testWidgets('a low page begins beside the arrow', (tester) async {
    late double start;
    final page = Builder(
      builder: (context) {
        start = Room.marginsOf(context).start;
        return const Placeholder();
      },
    );
    final ctx = await open(tester, phone: _phone.flipped, edges: _lying, page: page);

    expect(start, _lying.left + Room.column + Room.on(_phone.flipped).margin);
    expect(tester.getRect(arrow).right, lessThan(start));
    await ctx.finish();
  });

  group('a page that has scrolled', () {
    Future<(TestContext, ScrollController)> openLong(WidgetTester tester, {Size phone = _phone, Size? window}) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final page = Stack(
        children: [
          const Positioned.fill(child: Backdrop(artwork: null)),
          ListView(controller: scroll, children: const [SizedBox(height: 3000)]),
        ],
      );
      final ctx = await open(tester, phone: window == null ? phone : null, window: window, page: page);
      return (ctx, scroll);
    }

    double fade(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(find.ancestor(of: find.byType(EdgeFade), matching: find.byType(AnimatedOpacity)).first)
        .opacity;

    /// The one behind the page, wherever that is drawn.
    double top(WidgetTester tester) =>
        tester.getRect(find.descendant(of: find.byType(Backdrop), matching: find.byType(Stack)).first).top;

    testWidgets('goes out under the arrow, and takes its picture along', (tester) async {
      final (ctx, scroll) = await openLong(tester);
      expect((fade(tester), top(tester)), (0, 0));

      scroll.jumpTo(300);
      await ctx.settle();
      expect((fade(tester), top(tester)), (1, -300));
      await ctx.fingers.pull(const Offset(200, 200), const Offset(200, 780));
      await ctx.settle();

      expect((fade(tester), top(tester)), (0, 0));
      await ctx.finish();
    });

    testWidgets('leaves its picture where the arrow stands beside the page', (tester) async {
      final (ctx, scroll) = await openLong(tester, window: const Size(1280, 800));

      scroll.jumpTo(300);
      await ctx.settle();

      expect(find.byType(EdgeFade), findsNothing);
      expect(top(tester), 0);
      await ctx.finish();
    });
  });

  group('a finger that stays on the arrow', () {
    testWidgets('goes home, however far that is', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: _phone);
      await ctx.openSettings('Home');
      expect(find.byType(HomeView), findsNothing);
      push(ctx, const Placeholder());
      await ctx.settle();

      await ctx.fingers.hold(tester.getCenter(arrow));
      await ctx.settle();

      expect(arrow, findsNothing);
      expect(find.byType(HomeView), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('stops at a page on which something was begun', (tester) async {
      final ctx = await open(tester, phone: _phone);
      var asked = 0;
      push(ctx, PopScope(canPop: false, onPopInvokedWithResult: (_, _) => asked++, child: const Text('Begun')));
      push(ctx, const Placeholder());
      await ctx.settle();

      await ctx.fingers.hold(tester.getCenter(arrow));
      await ctx.settleMessages();
      await ctx.settle();

      expect(find.text('Begun'), findsOneWidget);
      expect(asked, 1);
      await ctx.finish();
    });
  });

  testWidgets('a finger closes a menu beside it, and not with the tap that opened it', (tester) async {
    final ctx = await open(tester, phone: const Size(820, 1180));
    final options = [const Option(value: 1, label: 'One')];
    showOptions(tester.element(find.byType(Placeholder)), title: 'Numbers', options: options).ignore();
    await tester.pump();
    await ctx.fingers.tap(const Offset(100, 600));
    await ctx.settleMessages();
    await ctx.settle();
    expect(find.text('Numbers'), findsOneWidget);

    await ctx.fingers.tap(const Offset(100, 600));
    await ctx.settleMessages();
    await ctx.settle();

    expect(find.text('Numbers'), findsNothing);
    expect(find.byType(Placeholder), findsOneWidget);
    await ctx.finish();
  });
}
