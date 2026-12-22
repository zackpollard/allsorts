import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/components/question.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

void main() {
  testWidgets('a page that finishes loading behind a message leaves the remote there', (tester) async {
    final page = Completer<Object?>();
    final ctx = TestContext(tester, {'GET /Items/m1': page});
    await ctx.start();
    await ctx.press([select]);
    ctx.socket.emit(SessionMessageType.generalCommand, {
      'Name': 'DisplayMessage',
      'Arguments': {'Text': 'Dinner is ready'},
    });
    await ctx.settle();
    expect(ctx.isHighlighted('OK'), isTrue);

    page.complete(newFilm(1));
    await ctx.settle();
    expect(ctx.isHighlighted('OK'), isTrue);
    await ctx.press([select]);

    expect(find.text('Dinner is ready'), findsNothing);
    expect(ctx.server.to('/Items/m1/PlaybackInfo'), isEmpty);
    expect(ctx.isHighlighted('Resume') || ctx.isHighlighted('Play'), isTrue);
    await ctx.finish();
  });

  testWidgets('a screen that asks for the remote gets it once it is in front', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    final context = tester.element(find.byType(ButtonRow).first);
    unawaited(askQuestion(context, title: 'Sure?', answers: [('Yes', true)]));
    await ctx.settle();

    final bar = tester.widget<ButtonRow>(find.byType(ButtonRow).first).focusNode!..requestFocus();
    await ctx.settle();
    expect(ctx.isHighlighted('Yes'), isTrue);
    expect(bar.hasFocus, isFalse);
    await ctx.press([select]);

    expect(bar.hasFocus, isTrue);
    await ctx.finish();
  });
}
