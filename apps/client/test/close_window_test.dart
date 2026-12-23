import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  /// What the system asks before it closes the window. Null while the app is not ready for that.
  AppExitResponse? answer;
  setUp(() => answer = null);
  void closeWindow() => unawaited(WidgetsBinding.instance.handleRequestAppExit().then((response) => answer = response));

  testWidgets('the server hears where a film stopped before the window closes', (tester) async {
    final report = Completer<Object?>();
    final ctx = TestContext(tester, {'POST /Sessions/Playing/Stopped': report});
    await ctx.start();
    await ctx.play(newFilm(1));

    closeWindow();
    await ctx.settle();
    expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
    expect(answer, isNull);
    report.complete(null);
    await ctx.settle();

    expect(answer, AppExitResponse.exit);
    await ctx.finish();
  });

  testWidgets('what was just changed is kept before the window closes, unless the disk hangs', (tester) async {
    for (final isWritten in [true, false]) {
      final writing = Completer<void>();
      final ctx = TestContext(tester, const {});
      ctx.platform.store.writing = writing.future;
      await ctx.start();
      answer = null;

      closeWindow();
      await ctx.settle();
      expect(answer, isNull);
      isWritten ? writing.complete() : await tester.pump(lastReportLimit);
      await tester.pump();

      expect(answer, AppExitResponse.exit);
      await ctx.finish();
    }
  });

  testWidgets('a server that is away does not hold the window', (tester) async {
    final ctx = TestContext(tester, {'POST /Sessions/Playing/Stopped': Completer<Object?>()});
    await ctx.start();
    await ctx.play(newFilm(1));

    closeWindow();
    await tester.pump(lastReportLimit);

    expect(answer, AppExitResponse.exit);
    await ctx.finish();
  });

  testWidgets('the window closes at once when nothing plays, also before anyone has signed in', (tester) async {
    for (final isSignedIn in [true, false]) {
      final ctx = TestContext(tester, const {});
      await ctx.start(isSignedIn: isSignedIn);
      answer = null;

      closeWindow();
      await tester.pump();

      expect(answer, AppExitResponse.exit);
      await ctx.finish();
    }
  });
}
