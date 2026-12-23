import 'package:client/constants.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/people_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// The picture moves, and the player is asked where it is by now.
Future<void> _move(TestContext ctx) {
  ctx.platform.player.sessions.last.position += const Duration(seconds: 1);
  return ctx.settle(playbackTick);
}

void main() {
  /// A film plays where the device shows that.
  Future<(TestContext, FakeControls)> given(
    WidgetTester tester, {
    WhileHidden whileHidden = WhileHidden.nothing,
    Map<String, Object?> extra = const {},
  }) async {
    final film = newFilm(1, extra: extra);
    final ctx = TestContext(tester, {'GET /Items/m1': film});
    final controls = ctx.platform.mediaControls = FakeControls();
    ctx.platform.whileHidden = whileHidden;
    await ctx.start();
    expect(controls.changes, 0, reason: 'nothing plays yet');
    await ctx.play(film);
    return (ctx, controls);
  }

  testWidgets('what plays is on the media controls of the device, and does what is pressed there', (tester) async {
    final (ctx, controls) = await given(tester);
    await _move(ctx);
    expect(controls.shown!.title.name, newFilm(1)['Name']);
    expect(controls.shown!.status, PlayingStatus.playing);
    expect(controls.shown!.speeds, ctx.platform.capabilities.speeds);

    controls.press(const ControlPress(ControlButton.pause));
    await ctx.settle();
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
    expect(controls.shown!.status, PlayingStatus.paused);
    controls.press(const ControlPress(ControlButton.stop));
    await ctx.settle();

    expect(controls.shown, isNull);
    await ctx.finish();
  });

  testWidgets('the picture is handed over as a file, wherever the server is', (tester) async {
    const song = {
      'Type': 'Audio',
      'MediaType': 'Audio',
      'ImageTags': {'Primary': 'cover'},
    };
    final ctx = TestContext(tester, {'GET /Items/m1': newFilm(1, extra: song)});
    final controls = ctx.platform.mediaControls = FakeControls();
    final pictures = ctx.servePictures();
    await ctx.start();

    await ctx.play(newFilm(1, extra: song));
    await ctx.settlePictures();

    expect(controls.shown!.title.picture, isNotEmpty);
    final asked = pictures.requests.where((uri) => uri.queryParameters['fillWidth'] == '$controlsPictureWidth');
    expect(asked.single.path, '/Items/m1/Images/Primary');
    await ctx.finish();
  });

  for (final (who, leave) in <(String, Future<void> Function(TestContext ctx))>[
    ('signed out', (ctx) => ctx.session.signOut()),
    ('was signed out by the server', (ctx) => ctx.services.accounts.expire('t1')),
    ('makes way for someone else', (ctx) async => ctx.services.accounts.active.value = null),
  ]) {
    testWidgets('someone who $who leaves nothing on them', (tester) async {
      final (ctx, controls) = await given(tester);
      expect(controls.shown, isNotNull);

      await tester.runAsync(() => leave(ctx));
      await ctx.settle();

      expect(controls.shown, isNull);
      expect(controls.isListenedTo, isFalse);
      await ctx.finish();
    });
  }

  testWidgets('someone who is signed out while the window is hidden leaves nothing on them, and no sound', (
    tester,
  ) async {
    final (ctx, controls) = await given(tester, whileHidden: WhileHidden.everything);
    hideApp(tester);
    await _move(ctx);
    expect(controls.shown!.status, PlayingStatus.playing);

    await tester.runAsync(() => ctx.services.accounts.expire('t1'));
    // Nothing is drawn, so nothing of the screen goes away either.
    await tester.runAsync(pumpEventQueue);

    expect(controls.shown, isNull);
    expect(controls.isListenedTo, isFalse);
    expect(ctx.platform.player.sessions.single.log.last, 'close');
    showApp(tester);
    await ctx.settle();
    expect(find.byType(PeopleScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('someone who is locked behind their PIN leaves nothing on them', (tester) async {
    final (ctx, controls) = await given(
      tester,
      whileHidden: WhileHidden.music,
      extra: const {'Type': 'Audio', 'MediaType': 'Audio'},
    );
    final accounts = ctx.services.accounts;
    await accounts.update(accounts.active.value!, (known) => known.copyWith(pin: () => '1234'));
    hideApp(tester);
    await ctx.settle(lockedReturnLimit);
    await _move(ctx);
    expect(controls.shown!.status, PlayingStatus.playing);

    showApp(tester);
    await ctx.settle();

    expect(find.byType(PeopleScreen), findsOneWidget);
    expect(controls.shown, isNull);
    await ctx.finish();
  });

  testWidgets('a theme song is not on them', (tester) async {
    final controls = FakeControls();
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [newFilm(1)],
      'GET /Items/m1': newFilm(1),
      'GET /Items/m1/ThemeMedia': {
        'ThemeSongsResult': {
          'OwnerId': 'm1',
          'Items': [
            {
              'Id': 'theme',
              'MediaType': 'Audio',
              'MediaSources': [
                {
                  'Id': 'theme',
                  'Container': 'mp3',
                  'MediaStreams': [
                    {'Type': 'Audio', 'Codec': 'aac'},
                  ],
                },
              ],
            },
          ],
        },
      },
    })..platform.mediaControls = controls;
    PersonPreferences(ctx.platform.store, 's1/u1').hasThemeSongs.value = true;
    await ctx.start();

    await ctx.press([down, select]);
    await ctx.settle(themeDelay * 2);

    expect(ctx.platform.player.sessions.single.log, contains('play'));
    expect(controls.changes, 0);
    await ctx.finish();
  });

  for (final (goesOn, isShown) in [(WhileHidden.nothing, false), (WhileHidden.everything, true)]) {
    testWidgets('out of sight they are ${isShown ? 'there' : 'gone'} where ${goesOn.name} goes on', (tester) async {
      final (ctx, controls) = await given(tester, whileHidden: goesOn);

      hideApp(tester);
      await ctx.settle();
      expect(controls.shown != null, isShown);
      controls.press(const ControlPress(ControlButton.play));
      await ctx.settle();
      expect(ctx.session.player.playback.isOpen, isShown);
      showApp(tester);
      await _move(ctx);

      expect(controls.shown!.status, isShown ? PlayingStatus.playing : PlayingStatus.paused);
      await ctx.finish();
    });
  }
}
