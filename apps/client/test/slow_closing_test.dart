import 'dart:async';

import 'package:client/input/back.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// Someone has a film on whose player takes long to close.
Future<(TestContext, Completer<void>)> _start(WidgetTester tester) async {
  final ctx = TestContext(tester, const {});
  await ctx.start();
  await ctx.play(newFilm(1));
  final hold = ctx.platform.player.sessions.single.holdClose = Completer();
  return (ctx, hold);
}

Future<void> leave(TestContext ctx) async {
  goBack();
  await ctx.settleMessages();
  await ctx.settle();
}

void main() {
  testWidgets('a film is left at once, and every key counts there', (tester) async {
    final (ctx, hold) = await _start(tester);

    // The controls go first.
    await leave(ctx);
    await leave(ctx);
    expect(find.byType(PlayerScreen), findsNothing);
    await ctx.press([down, select]);
    await ctx.settle();

    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(ctx.platform.player.sessions.single.log, isNot(contains('close')));
    hold.complete();
    await ctx.finish();
  });

  testWidgets('the next film says that it loads, can be left, and opens once the last one is closed', (tester) async {
    final (ctx, hold) = await _start(tester);

    await ctx.play(newFilm(2));
    await ctx.settle(closingLimit * 3);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(ctx.session.player.state.value.phase, QueuePhase.loading);
    expect(ctx.platform.player.sessions, hasLength(1));
    await leave(ctx);
    expect(find.byType(PlayerScreen), findsNothing);

    await ctx.play(newFilm(2));
    hold.complete();
    await ctx.settle();

    expect(ctx.platform.player.sessions, hasLength(2));
    expect(ctx.session.player.playback.state.value.item?.id, 'm2');
    await ctx.finish();
  });
}
