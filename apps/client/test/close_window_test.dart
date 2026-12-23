import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:client/screens/books/text_reader.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'books_test.dart' show newBook, newStory, openBookOf, savedPlaces;
import 'harness.dart';
import 'music_server.dart' show MusicSteps, songAnswers;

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

  testWidgets('a book that was read up to its end is finished before the window closes', (tester) async {
    final mark = Completer<Object?>();
    final ctx = await openBookOf(
      tester,
      item: newBook('b1', ticks: textTicks(0.999)),
      file: newStory(),
      extra: {'POST /UserPlayedItems/b1': mark},
    );
    await ctx.press([right]);

    closeWindow();
    await ctx.settle();
    expect(savedPlaces(ctx, '/Sessions/Playing/Stopped'), hasLength(1));
    expect(ctx.server.to('/UserPlayedItems/b1'), hasLength(1));
    expect(answer, isNull);
    mark.complete(null);
    await ctx.settle();

    expect(answer, AppExitResponse.exit);
    await ctx.finish();
    expect(savedPlaces(ctx, '/Sessions/Playing/Stopped'), hasLength(1));
  });

  testWidgets('the page reached while music plays is kept, also right after the last one', (tester) async {
    final ctx = await openBookOf(tester, item: newBook('b1'), file: newStory(), extra: songAnswers);
    await ctx.playSongs(1);
    await ctx.back();
    await ctx.press([right]);
    await ctx.press([right]);
    final reading = tester.widget<TextReader>(find.byType(TextReader)).reading;

    closeWindow();
    await ctx.settle();

    expect(answer, AppExitResponse.exit);
    final stops = {
      for (final request in ctx.server.to('/Sessions/Playing/Stopped'))
        if (request.body case {'ItemId': final Object id, 'PositionTicks': final int ticks}) id: ticks,
    };
    expect(stops.keys, unorderedEquals(['b1', 's1']));
    expect(stops['b1'], textTicks(reading.progress));
    await ctx.finish();
  });

  testWidgets('a book that was just left does not lose its place when the window closes', (tester) async {
    final report = Completer<Object?>();
    final ctx = await openBookOf(
      tester,
      item: newBook('b1'),
      file: newStory(),
      extra: {'POST /Sessions/Playing/Stopped': report},
    );
    await ctx.back();

    closeWindow();
    await ctx.settle();
    expect(answer, isNull);
    report.complete(null);
    await ctx.settle();

    expect(answer, AppExitResponse.exit);
    expect(ctx.server.to('/UserPlayedItems/b1'), isEmpty);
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
