import 'package:client/constants.dart';
import 'package:client/screens/player_controls.dart';
import 'package:flutter_test/flutter_test.dart';

import 'episodes.dart';
import 'harness.dart';

void main() {
  testWidgets('nothing is drawn while a film plays and nobody needs more than its picture', (tester) async {
    final ctx = TestContext(tester, newSeriesAnswers());
    await ctx.start();
    await ctx.play(newEpisode(1));
    final session = ctx.platform.player.sessions.single;
    Future<void> watch() {
      session.position += playbackTick;
      return tester.binding.delayed(playbackTick);
    }

    for (var i = 0; i < 20; i++) {
      await watch();
      await tester.pump();
    }
    expect(find.byType(PlayerControls), findsNothing);

    for (var i = 0; i < 20; i++) {
      await watch();
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'at ${session.position}');
    }
    expect(ctx.session.player.playback.position.value, session.position);
    await ctx.finish();
  });
}
