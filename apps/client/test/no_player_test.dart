import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'music_server.dart';

void main() {
  const reason = "Nothing can play, because the player of Everyfin didn't start. Installing Everyfin again may help";

  testWidgets('a film says that there is no player, and Back leaves it', (tester) async {
    final film = newFilm(1);
    final ctx = TestContext(tester, {
      'GET /Items/m1': film,
      'POST /Items/m1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
    });
    ctx.platform.player.isMissing = true;
    await ctx.start();

    await ctx.play(film);
    await ctx.settle();
    expect(find.text(reason), findsOneWidget);
    expect(find.text('Play another way'), findsNothing);
    await ctx.shoot('no_player');

    await ctx.back();
    await ctx.settle();
    expect(find.text(reason), findsNothing);
    await ctx.finish();
  });

  testWidgets('a song says so too, and stays', (tester) async {
    final ctx = TestContext(tester, MusicServer(songs: 3, answers: const {}).all());
    ctx.platform.player.isMissing = true;
    await ctx.start();

    await ctx.playSongs(3);
    await ctx.settle();

    expect(find.text(reason), findsOneWidget);
    expect(find.text('Song 1'), findsOneWidget);
    await ctx.finish();
  });
}
