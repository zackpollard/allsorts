import 'package:client/components/option_menu.dart';
import 'package:client/components/volume.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/screens/player/subtitle_timing.dart';
import 'package:client/screens/player_controls.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';
import 'test_mouse.dart';

const _window = Size(1280, 800);

/// On the picture, away from everything over it.
const _picture = Offset(640, 300);

void main() {
  PlaybackPhase phaseOf(TestContext ctx) => ctx.session.player.playback.state.value.phase;

  bool hasControls() => find.byType(PlayerControls).evaluate().isNotEmpty;

  int levelOf(TestContext ctx) => ctx.session.player.playback.volume.value.level;

  Future<(TestContext, TestMouse)> play(WidgetTester tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.play(newFilm(1));
    final mouse = TestMouse(ctx);
    await mouse.moveTo(_picture);
    return (ctx, mouse);
  }

  testWidgets('the controls come with the mouse, and go with its pointer', (tester) async {
    final (ctx, mouse) = await play(tester);
    await ctx.settle(controlsTimeout);
    expect((hasControls(), mouse.isShown), (false, false));
    expect(mouse.cursor, SystemMouseCursors.none);

    await mouse.moveTo(_picture + const Offset(5, 0));
    expect((hasControls(), mouse.isShown), (true, true));
    await ctx.settle(controlsTimeout - const Duration(seconds: 2));
    await mouse.moveTo(_picture);
    await ctx.settle(controlsTimeout - const Duration(seconds: 2));
    expect((hasControls(), mouse.isShown), (true, true));
    await ctx.settle(const Duration(seconds: 2));

    expect((hasControls(), mouse.isShown), (false, false));
    await ctx.finish();
  });

  testWidgets('a click pauses and goes on, and both stay while it is paused', (tester) async {
    final (ctx, mouse) = await play(tester);

    await mouse.press();
    expect(phaseOf(ctx), PlaybackPhase.paused);
    await ctx.settle(controlsTimeout * 2);
    expect((hasControls(), mouse.isShown), (true, true));
    await mouse.press();

    expect(phaseOf(ctx), PlaybackPhase.playing);
    await ctx.settle(controlsTimeout);
    expect((hasControls(), mouse.isShown), (false, false));
    await ctx.finish();
  });

  testWidgets('the sign before the line is a button, and shows what it does', (tester) async {
    final (ctx, mouse) = await play(tester);

    await mouse.click(find.byIcon(AppIcons.pause));
    expect(phaseOf(ctx), PlaybackPhase.paused);
    expect(find.byIcon(AppIcons.pause), findsNothing);

    await mouse.click(find.byIcon(AppIcons.play));
    expect(phaseOf(ctx), PlaybackPhase.playing);
    await ctx.finish();
  });

  testWidgets('arrows in the box for the timing of subtitles move them', (tester) async {
    final (ctx, mouse) = await play(tester);
    final offset = ctx.session.player.playback.subtitleOffset;
    adjustSubtitleTiming(tester.element(find.byType(PlayerScreen)), ctx.session.player.playback).ignore();
    await ctx.settle();
    final earlier = tester.getCenter(find.byIcon(AppIcons.arrowLeft));

    for (final (icon, milliseconds) in [
      (AppIcons.arrowLeft, 100),
      (AppIcons.rewind, 600),
      (AppIcons.arrowRight, 500),
      (AppIcons.forward, 0),
      (AppIcons.forward, -500),
    ]) {
      await mouse.click(find.byIcon(icon));
      expect(offset.value, Duration(milliseconds: milliseconds));
      expect(mouse.cursor, SystemMouseCursors.click);
      // They stay under the mouse, for the next click.
      expect(tester.getCenter(find.byIcon(AppIcons.arrowLeft)), earlier);
    }
    expect(find.bySemanticsLabel('0.5 s later'), findsWidgets);
    await mouse.moveTo(_picture + const Offset(500, 200));
    await mouse.press();

    expect(find.text('Subtitle timing'), findsNothing);
    expect(offset.value, const Duration(milliseconds: -500));
    expect(phaseOf(ctx), PlaybackPhase.playing);
    await ctx.finish();
  });

  testWidgets('a TV has no arrows for the timing of subtitles', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.play(newFilm(1));

    adjustSubtitleTiming(tester.element(find.byType(PlayerScreen)), ctx.session.player.playback).ignore();
    await ctx.settle();

    expect(find.text('Subtitle timing'), findsOneWidget);
    expect(find.byIcon(AppIcons.arrowLeft), findsNothing);
    await ctx.finish();
  });

  testWidgets('a double click fills the screen, and pauses nothing', (tester) async {
    final (ctx, mouse) = await play(tester);

    await mouse.press(times: 2);

    expect(ctx.platform.fullScreen!.isOn.value, isTrue);
    expect(ctx.platform.player.sessions.single.log, isNot(contains('pause')));
    await ctx.finish();
  });

  group('the click that brings the window to the front is not for the picture', () {
    testWidgets('when it comes before the window is there', (tester) async {
      final (ctx, mouse) = await play(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);

      await mouse.press();

      expect(phaseOf(ctx), PlaybackPhase.playing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await ctx.finish();
    });

    testWidgets('when it comes right after', (tester) async {
      final (ctx, mouse) = await play(tester);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 20));

      await mouse.press();
      expect(phaseOf(ctx), PlaybackPhase.playing);
      await mouse.press();

      expect(phaseOf(ctx), PlaybackPhase.paused);
      await ctx.finish();
    });
  });

  testWidgets('a double click on the button that plays a film does not pause it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.press([down, enterKey]);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.textContaining('Play').first);

    final place = tester.getCenter(find.textContaining('Play').first);
    for (var i = 0; i < 2; i++) {
      final click = TestPointer(50 + i, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(click.down(place));
      await tester.sendEventToBinding(click.up());
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await ctx.settle();

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(phaseOf(ctx), PlaybackPhase.playing);
    await ctx.finish();
  });

  testWidgets('a click on the subtitles is for the picture behind them', (tester) async {
    final (ctx, mouse) = await play(tester);
    ctx.session.player.playback.subtitle.value = SubtitleText(main: SubtitleWords.read('Good day'));
    await ctx.settle();

    await mouse.click(find.text('Good day'));

    expect(phaseOf(ctx), PlaybackPhase.paused);
    await ctx.finish();
  });

  testWidgets('the wheel makes it louder and quieter, says how loud, and that stays', (tester) async {
    final (ctx, mouse) = await play(tester);

    await mouse.scroll(53 * 3);
    expect(levelOf(ctx), 85);
    expect(ctx.platform.player.sessions.single.log.last, 'volume 0.85');
    expect(find.text('Volume 85%'), findsOneWidget);
    await mouse.scroll(-53);
    expect(levelOf(ctx), 90);
    await ctx.settle(const Duration(seconds: 2));

    expect(find.textContaining('Volume'), findsNothing);
    expect(ctx.platform.store.values['volume'], '90');
    await ctx.finish();
  });

  testWidgets('where the device has keys for that, the wheel and a touchpad leave it alone', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: const Size(1180, 820));
    await ctx.play(newFilm(1));
    final mouse = TestMouse(ctx);
    await mouse.moveTo(_picture);

    await mouse.scroll(53 * 3);
    await pan(ctx, _picture, by: const Offset(0, -200));

    expect(levelOf(ctx), PlaybackVolume.highest);
    expect(find.textContaining('Volume'), findsNothing);
    await ctx.finish();
  });

  testWidgets('over a menu the wheel is for the menu', (tester) async {
    final (ctx, mouse) = await play(tester);
    await ctx.press([LogicalKeyboardKey.tab, down, enterKey]);
    await mouse.pointAt(find.byWidgetPredicate((widget) => widget is OptionList));

    await mouse.scroll(53 * 3);

    expect(levelOf(ctx), PlaybackVolume.highest);
    await ctx.finish();
  });

  testWidgets('the line sets how loud it is, and the button beside it turns the sound off', (tester) async {
    final (ctx, mouse) = await play(tester);
    final line = find.byType(VolumeSlider);

    await mouse.click(line);
    expect(levelOf(ctx), 50);
    await mouse.moveTo(tester.getCenter(line) - const Offset(500, 0));
    expect(levelOf(ctx), 50);
    await mouse.drag(line, by: const Offset(300, 0));
    expect(levelOf(ctx), 100);
    await mouse.click(find.bySemanticsLabel('Mute'));

    expect(ctx.session.player.playback.volume.value.isMuted, isTrue);
    expect(find.bySemanticsLabel('Unmute'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the keys reach the button for full screen, at the end of the line', (tester) async {
    final (ctx, _) = await play(tester);

    await ctx.press([LogicalKeyboardKey.tab, down, for (var i = 0; i < 20; i++) right, enterKey]);
    expect(ctx.platform.fullScreen!.isOn.value, isTrue);
    await ctx.press([left, enterKey]);

    expect(ctx.session.player.playback.volume.value.isMuted, isTrue);
    await ctx.finish();
  });

  testWidgets('its button for going back leaves the video at once', (tester) async {
    final (ctx, mouse) = await play(tester);
    expect(hasControls(), isTrue);

    await mouse.press(button: kBackMouseButton);

    expect(find.byType(PlayerScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('going over the picture builds nothing again', (tester) async {
    final (ctx, mouse) = await play(tester);

    final built = await countBuilt<PlayerControls>(() async {
      for (var i = 0; i < 10; i++) {
        await mouse.moveTo(_picture + Offset(10.0 * i, 0));
      }
    });

    expect(built, 0);
    await ctx.finish();
  });

  testWidgets('nobody who moves the mouse is asked whether they are still watching', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: _window);
    await ctx.session.player.playAll([BaseItemDto(newFilm(1)), BaseItemDto(newFilm(2))]);
    await ctx.settle();
    ctx.session.preferences.stillWatching.value = StillWatchingLimit.short;
    final mouse = TestMouse(ctx);
    final session = ctx.platform.player.sessions.single;
    // A picture that stood still for so long would count as stuck.
    const step = Duration(seconds: 4);
    for (var watched = Duration.zero; watched < StillWatchingLimit.short.duration; watched += step) {
      session.position = Duration(seconds: watched.inSeconds % 8);
      await tester.pump(step);
      if (watched.inMinutes == 30) {
        await mouse.moveTo(_picture + Offset(watched.inSeconds % 60, 0));
      }
    }

    session.position = const Duration(minutes: 90);
    await ctx.settle();
    session.sink.add(const PlayerEnded());
    await ctx.settle();

    expect(find.text('Are you still watching?'), findsNothing);
    expect(ctx.platform.player.sessions, hasLength(2));
    await ctx.finish();
  });

  testWidgets('music has a line for it too', (tester) async {
    final ctx = TestContext(tester, songAnswers);
    await ctx.start(window: _window);
    await ctx.playSongs(1);
    final mouse = TestMouse(ctx);

    await mouse.click(find.byType(VolumeSlider));
    expect(levelOf(ctx), 50);
    await mouse.click(find.bySemanticsLabel('Mute'));

    expect(ctx.session.player.playback.volume.value.isMuted, isTrue);
    await ctx.finish();
  });

  testWidgets('a TV has none of it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.play(newFilm(1));
    await ctx.settle(controlsTimeout);
    expect(hasControls(), isFalse);

    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.addPointer(location: Offset.zero));
    await tester.sendEventToBinding(mouse.hover(_picture));
    await ctx.settle();
    expect(hasControls(), isFalse);
    await ctx.press([down]);

    expect(find.byType(VolumeSlider), findsNothing);
    expect(find.bySemanticsLabel('Full screen'), findsNothing);
    await ctx.finish();
  });
}
