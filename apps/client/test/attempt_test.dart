import 'dart:async';

import 'package:client/screens/attempt.dart';
import 'package:client/screens/home_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

void main() {
  for (final (reason, fail) in [('that worked', false), ('that failed', true)]) {
    testWidgets('the next person does not hear of something $reason', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      final answer = Completer<void>();
      final context = tester.element(find.byType(HomeView));
      final attempted = attempt(context, () => answer.future, done: 'Requested');
      await ctx.services.accounts.activate(null);
      await ctx.settle();

      fail ? answer.completeError(const ServerUnreachable('silent')) : answer.complete();
      await ctx.settle();

      expect(await attempted, !fail);
      expect(find.text('Requested'), findsNothing);
      expect(find.textContaining('server'), findsNothing);
      await ctx.finish();
    });
  }
}
