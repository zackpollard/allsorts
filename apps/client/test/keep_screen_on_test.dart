import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  testWidgets('the screen is kept on while a film moves, and no longer', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    expect(ctx.platform.isScreenKeptOn, isFalse);

    await ctx.play(newFilm(1));
    expect(ctx.platform.isScreenKeptOn, isTrue);
    await ctx.session.player.pause();
    await ctx.settle();
    expect(ctx.platform.isScreenKeptOn, isFalse);
    await ctx.session.player.unpause();
    await ctx.settle();
    expect(ctx.platform.isScreenKeptOn, isTrue);
    hideApp(tester);
    await ctx.settle();

    expect(ctx.platform.isScreenKeptOn, isFalse);
    showApp(tester);
    await ctx.finish();
  });

  testWidgets('a song leaves the screen to the device', (tester) async {
    final song = newFilm(1, extra: {'Type': 'Audio', 'MediaType': 'Audio'});
    final ctx = TestContext(tester, {'GET /Items/m1': song});
    await ctx.start();

    await ctx.play(song);

    expect(ctx.session.player.isMoving, isTrue);
    expect(ctx.platform.isScreenKeptOn, isFalse);
    await ctx.finish();
  });
}
