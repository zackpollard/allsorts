import 'package:client/components/reading_page.dart';
import 'package:client/constants.dart';
import 'package:client/screens/home_shell.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

Finder get _page => find.byType(ReadingPage);

double _distance(WidgetTester tester) =>
    tester.state<ScrollableState>(find.descendant(of: _page, matching: find.byType(Scrollable))).position.pixels;

Future<TestContext> _open(WidgetTester tester, List<Widget> children) async {
  final ctx = TestContext(tester, const {'GET /Users/Me': <String, Object?>{}});
  await ctx.start();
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
