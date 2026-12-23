import 'package:client/components/reading_page.dart';
import 'package:client/constants.dart';
import 'package:client/screens/home_shell.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'test_mouse.dart';

Finder get _page => find.byType(ReadingPage);

double _distance(WidgetTester tester) =>
    tester.state<ScrollableState>(find.descendant(of: _page, matching: find.byType(Scrollable))).position.pixels;

Future<TestContext> _open(WidgetTester tester, List<Widget> children, {Size? window}) async {
  final ctx = TestContext(tester, const {'GET /Users/Me': <String, Object?>{}});
  await ctx.start(window: window);
  openReadingPage(tester.element(find.byType(HomeShell)), title: 'Story', children: children);
  await ctx.settle();
  return ctx;
}

void main() {
  testWidgets('quick presses all count', (tester) async {
    final ctx = await _open(tester, const [SizedBox(height: 5000)]);
    await ctx.press([down]);
    final step = _distance(tester);
    expect(step, greaterThan(0));

    await ctx.press([down, down, down]);
    expect(_distance(tester), 4 * step);

    await ctx.press([up, up, up, up]);
    expect(_distance(tester), 0);
    await ctx.finish();
  });

  testWidgets('after the wheel, an arrow goes on from what is on the screen', (tester) async {
    final ctx = await _open(tester, const [SizedBox(height: 5000)], window: const Size(1280, 800));
    await ctx.press([down]);
    final step = _distance(tester);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(_page);

    await mouse.scroll(1500);
    expect(_distance(tester), step + 1500);
    await ctx.press([down, down]);
    expect(_distance(tester), 3 * step + 1500);
    await mouse.scroll(-500);
    await ctx.press([up]);

    expect(_distance(tester), 2 * step + 1000);
    await ctx.finish();
  });

  testWidgets('leaves time to read before the screensaver comes', (tester) async {
    final ctx = await _open(tester, const [SizedBox(height: 5000)]);
    ctx.services.preferences.screensaverMinutes.value = 1;

    await ctx.settle(readingLimit - const Duration(minutes: 1));
    expect(ctx.services.idle.isIdle.value, isFalse);
    await ctx.settle(const Duration(minutes: 2));
    expect(ctx.services.idle.isIdle.value, isTrue);

    await ctx.press([down]);
    await ctx.back();
    await ctx.settle(const Duration(minutes: 2));
    expect(ctx.services.idle.isIdle.value, isTrue);
    await ctx.finish();
  });
}
