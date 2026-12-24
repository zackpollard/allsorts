import 'dart:async';

import 'package:client/constants.dart';
import 'package:client/screens/music/music_rest.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

final _song = newFilm(1, extra: {'Type': 'Audio', 'MediaType': 'Audio'});
final _next = newFilm(2, extra: {'Type': 'Audio', 'MediaType': 'Audio'});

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
    final ctx = TestContext(tester, {'GET /Items/m1': _song});
    await ctx.start();

    await ctx.play(_song);

    expect(ctx.session.player.isMoving, isTrue);
    expect(ctx.platform.isScreenKeptOn, isFalse);
    await ctx.finish();
  });

  testWidgets('a song keeps the screen on where the screensaver of the device would end it', (tester) async {
    final ctx = TestContext(tester, {'GET /Items/m1': _song})..platform.screensaverHidesApp = true;
    await ctx.start();

    await ctx.play(_song);
    expect(ctx.platform.isScreenKeptOn, isTrue);
    await ctx.session.player.pause();
    await ctx.settle();
    expect(ctx.platform.isScreenKeptOn, isFalse);
    await ctx.session.player.unpause();
    await ctx.settle();
    expect(ctx.platform.isScreenKeptOn, isTrue);
    // A film after it needs the screen for itself.
    await ctx.play(newFilm(2));

    expect(ctx.platform.isScreenKeptOn, isTrue);
    expect(ctx.services.idle.isHeldBack, isTrue);
    await ctx.session.player.stop();
    await ctx.settle();
    expect(ctx.platform.isScreenKeptOn, isFalse);
    expect(ctx.services.idle.isHeldBack, isFalse);
    await ctx.finish();
  });

  for (final (hidesApp, rests) in [(true, true), (false, false)]) {
    testWidgets('without a screensaver, music on another page ${rests ? 'gets' : 'does not get'} small on black where '
        'the device ${hidesApp ? 'may not protect' : 'protects'} the screen', (tester) async {
      final ctx = TestContext(tester, {'GET /Items/m1': _song})..platform.screensaverHidesApp = hidesApp;
      await ctx.start();
      ctx.services.preferences.screensaver.value = ScreensaverKind.off;
      await ctx.play(_song);
      await ctx.back();

      await tester.pump(musicRestDelay);
      await ctx.settle();

      expect(find.byType(MusicRest), rests ? findsOneWidget : findsNothing);
      await ctx.finish();
    });
  }

  for (final kind in [ScreensaverKind.off, ScreensaverKind.clock]) {
    testWidgets('an album whose songs are short gets small five minutes after the last key with ${kind.name}', (
      tester,
    ) async {
      final ctx = TestContext(tester, {'GET /Items/m1': _song, 'GET /Items/m2': _next})
        ..platform.screensaverHidesApp = true;
      await ctx.start();
      ctx.services.preferences.screensaver.value = kind;
      unawaited(ctx.session.player.playAll([BaseItemDto(_song), BaseItemDto(_next)]));
      await ctx.settle();
      await ctx.back();

      await tester.pump(musicRestDelay - const Duration(minutes: 1));
      ctx.platform.player.sessions.last.sink.add(const PlayerEnded());
      await ctx.settle();
      expect(ctx.session.player.state.value.item?.id, 'm2');
      expect(find.byType(MusicRest), findsNothing);
      await tester.pump(const Duration(minutes: 1));
      await ctx.settle();

      expect(find.byType(MusicRest), findsOneWidget);
      await ctx.finish();
    });
  }
}
