import 'package:client/dev/busy.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _pad = Size(1376, 1032);

void main() {
  Future<TestContext> start(WidgetTester tester, {bool isSignedIn = true}) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(isSignedIn: isSignedIn, phone: _pad);
    return ctx;
  }

  testWidgets('nobody is busy where the app has only been opened', (tester) async {
    for (final isSignedIn in [true, false]) {
      final ctx = await start(tester, isSignedIn: isSignedIn);

      expect(isBusy(ctx.services, ctx.running!.session.value), isFalse, reason: 'signed in: $isSignedIn');
      await ctx.finish();
    }
  });

  testWidgets('somebody is while there are pictures to look at, or something to read', (tester) async {
    final ctx = await start(tester);
    final idle = ctx.services.idle;

    for (final begin in [idle.stayAwake, () => idle.leaveTime(const Duration(hours: 1))]) {
      final end = begin();
      expect(isBusy(ctx.services, null), isTrue);

      end();
      expect(isBusy(ctx.services, null), isFalse);
    }
    await ctx.finish();
  });

  testWidgets('somebody is while something plays, and while it is paused', (tester) async {
    final ctx = await start(tester);

    await ctx.play(newFilm(1));
    expect(isBusy(ctx.services, ctx.session), isTrue);

    await ctx.session.player.pause();
    await ctx.settle();
    expect(isBusy(ctx.services, ctx.session), isTrue);

    await ctx.session.player.stop();
    await ctx.settle();
    expect(isBusy(ctx.services, ctx.session), isFalse);
    await ctx.finish();
  });

  testWidgets('somebody is while they type', (tester) async {
    final ctx = await start(tester, isSignedIn: false);

    await ctx.press([enterKey]);

    expect(isBusy(ctx.services, null), isTrue);
    await ctx.finish();
  });
}
