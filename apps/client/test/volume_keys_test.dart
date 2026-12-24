import 'package:client/components/button_row.dart';
import 'package:client/constants.dart';
import 'package:client/input/remote.dart';
import 'package:client/screens/live_tv/channel_list.dart';
import 'package:client/screens/live_tv/live_controls.dart';
import 'package:client/screens/player/offer_view.dart';
import 'package:client/screens/player/timeline.dart';
import 'package:client/screens/player_controls.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'music_server.dart';
import 'test_mouse.dart';

const _window = Size(1280, 800);
const _tab = LogicalKeyboardKey.tab;
const _shift = LogicalKeyboardKey.shiftLeft;
const _plus = LogicalKeyboardKey.numpadAdd;
const _minus = LogicalKeyboardKey.minus;

void main() {
  int levelOf(TestContext ctx) => ctx.session.player.playback.volume.value.level;

  PlaybackPhase phaseOf(TestContext ctx) => ctx.session.player.playback.state.value.phase;

  bool isAt(WidgetTester tester, Type type) => find
      .descendant(of: find.byType(type), matching: find.byType(RemoteArea))
      .evaluate()
      .followedBy(find.ancestor(of: find.byType(type), matching: find.byType(RemoteArea)).evaluate())
      .any((area) => (area.widget as RemoteArea).focusNode?.hasPrimaryFocus ?? false);

  bool isOnLine(WidgetTester tester) => tester.widget<TimelineTrack>(find.byType(TimelineTrack)).hasFocus;

  bool isOnButton(WidgetTester tester) => tester.widget<ButtonRow>(find.byType(ButtonRow)).focusNode!.hasFocus;

  Future<TestContext> play(
    WidgetTester tester, {
    Map<String, Object?> answers = const {},
    Size? window = _window,
  }) async {
    final ctx = TestContext(tester, answers);
    await ctx.start(window: window);
    await ctx.play(newFilm(1));
    return ctx;
  }

  group('over a video at a desk', () {
    testWidgets('up and down turn the volume, also while they are held', (tester) async {
      final ctx = await play(tester);

      await ctx.press([down, down]);
      expect(levelOf(ctx), 90);
      expect(find.text('Volume 90%'), findsOneWidget);
      await ctx.settle(controlsTimeout);
      expect(find.byType(PlayerControls), findsNothing);
      await ctx.press([up]);
      expect(levelOf(ctx), 95);
      expect(find.byType(PlayerControls), findsNothing);
      await ctx.hold(down);

      expect(levelOf(ctx), 80);
      await ctx.finish();
    });

    testWidgets('they still do when something else than the arrows brought the controls', (tester) async {
      final ctx = await play(tester);
      final mouse = TestMouse(ctx);

      await mouse.moveTo(const Offset(640, 300));
      await mouse.press();
      expect(phaseOf(ctx), PlaybackPhase.paused);
      await ctx.press([down]);
      await ctx.press([LogicalKeyboardKey.space, down]);
      await ctx.press([right, down]);
      await mouse.click(find.byType(TimelineTrack));
      await ctx.press([down]);

      expect(levelOf(ctx), 80);
      expect(isOnLine(tester), isFalse);
      await ctx.finish();
    });

    testWidgets('going over a button leaves every key to the video', (tester) async {
      final ctx = await play(tester);
      final mouse = TestMouse(ctx);
      await ctx.press([down]);

      Future<void> goOver() async {
        await mouse.pointAt(find.bySemanticsLabel('Mute'));
        await mouse.moveTo(const Offset(640, 300));
      }

      await goOver();
      expect(isOnButton(tester), isFalse);
      await ctx.press([down, up, down]);
      expect(levelOf(ctx), 90);
      await goOver();
      await ctx.press([right]);
      await ctx.settle();
      expect(ctx.platform.player.sessions.single.log.last, 'seek 30');
      await goOver();
      await ctx.press([enterKey]);

      expect(phaseOf(ctx), PlaybackPhase.paused);
      expect(isOnLine(tester), isTrue);
      await ctx.finish();
    });

    testWidgets('so does a click on one, until Tab or Enter goes on from there', (tester) async {
      final ctx = await play(tester);
      final mouse = TestMouse(ctx);

      await mouse.click(find.bySemanticsLabel('Mute'));
      await mouse.press();
      await ctx.press([down]);
      expect(levelOf(ctx), 95);
      await mouse.click(find.bySemanticsLabel('Mute'));
      await mouse.press();
      await ctx.press([right]);
      await ctx.settle();
      expect(ctx.platform.player.sessions.single.log.last, 'seek 30');

      await mouse.click(find.bySemanticsLabel('Mute'));
      await ctx.press([enterKey, down]);
      expect(ctx.session.player.playback.volume.value.isMuted, isFalse);
      expect(isOnButton(tester), isTrue);
      await mouse.click(find.byType(TimelineTrack));
      await mouse.pointAt(find.bySemanticsLabel('Mute'));
      await ctx.press([_tab, up]);

      expect(isOnLine(tester), isTrue);
      expect(levelOf(ctx), 95);
      await ctx.finish();
    });

    testWidgets('a click on the picture takes the arrows back from the buttons', (tester) async {
      final ctx = await play(tester);
      final mouse = TestMouse(ctx);
      await ctx.press([_tab, down]);
      expect(isOnButton(tester), isTrue);

      await mouse.moveTo(const Offset(640, 300));
      await mouse.press();
      await mouse.pointAt(find.bySemanticsLabel('Mute'));
      await ctx.press([down]);

      expect(levelOf(ctx), 95);
      await ctx.finish();
    });

    testWidgets('Enter pauses and goes to the controls, where the arrows are for those', (tester) async {
      final ctx = await play(tester);

      await ctx.press([enterKey]);
      expect(phaseOf(ctx), PlaybackPhase.paused);
      expect(isOnLine(tester), isTrue);
      await ctx.press([down]);
      expect(isOnLine(tester), isFalse);
      await ctx.press([up]);

      expect(isOnLine(tester), isTrue);
      expect(levelOf(ctx), PlaybackVolume.highest);
      await ctx.finish();
    });

    testWidgets('Tab goes round the controls, and leaves the video alone', (tester) async {
      final ctx = await play(tester);
      await ctx.settle(controlsTimeout);

      await ctx.press([_tab]);
      expect(isOnLine(tester), isTrue);
      final buttons = tester.widget<ButtonRow>(find.byType(ButtonRow)).actions;
      for (final _ in buttons) {
        await ctx.press([_tab]);
        expect(isOnLine(tester), isFalse);
      }
      await ctx.press([_tab]);
      expect(isOnLine(tester), isTrue);
      await ctx.back();
      expect(find.byType(PlayerControls), findsNothing);
      await ctx.chord(_shift, _tab);
      expect(isOnLine(tester), isFalse);
      await ctx.press([up]);

      expect(isOnLine(tester), isTrue);
      expect(levelOf(ctx), PlaybackVolume.highest);
      expect(phaseOf(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('an offer that comes up leaves them alone, and Enter is for it', (tester) async {
      final film = {
        ...newFilm(500),
        'Chapters': [
          {'Name': 'Opening Credits', 'StartPositionTicks': 0},
          {'Name': 'The harbour', 'StartPositionTicks': const Duration(seconds: 90).inTicks},
        ],
      };
      final ctx = TestContext(tester, {
        'POST /Items/m500/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
      });
      await ctx.start(window: _window);
      await ctx.play(film);
      ctx.platform.player.sessions.last.position = const Duration(seconds: 40);
      await ctx.settle();
      expect(find.byType(OfferView), findsOneWidget);
      expect(isAt(tester, OfferView), isTrue);

      await ctx.press([down]);
      expect(levelOf(ctx), 95);
      await ctx.press([_tab]);
      expect(isOnLine(tester), isTrue);
      await ctx.press([up]);
      expect(isAt(tester, OfferView), isTrue);
      await ctx.press([down]);
      expect(isOnLine(tester), isTrue);
      await ctx.press([up, enterKey]);

      expect(ctx.platform.player.sessions.last.log.last, 'seek 90');
      expect(levelOf(ctx), 95);
      await ctx.finish();
    });
  });

  group('on a channel at a desk', () {
    testWidgets('they turn the volume too, and Enter shows what is on', (tester) async {
      final ctx = await LiveTvServer(tester).open(window: _window);
      await ctx.press([enterKey]);
      await ctx.settle(controlsTimeout * 1.5);

      await ctx.press([down]);
      expect(levelOf(ctx), 95);
      expect(find.byType(ChannelList), findsNothing);
      await ctx.press([enterKey]);
      expect(find.byType(LiveControls), findsOneWidget);
      expect(phaseOf(ctx), PlaybackPhase.playing);
      await ctx.press([down]);

      expect(levelOf(ctx), 95);
      await ctx.finish();
    });

    testWidgets('a dash makes it quieter, except within a number', (tester) async {
      final ctx = await LiveTvServer(tester).open(window: _window);
      await ctx.press([enterKey]);
      await ctx.settle();

      await ctx.press([_minus]);
      expect(levelOf(ctx), 95);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.press([LogicalKeyboardKey.digit1]);
      await ctx.press([_minus]);

      expect(find.text('1-'), findsOneWidget);
      expect(levelOf(ctx), 95);
      await ctx.finish();
    });
  });

  group('plus and minus', () {
    testWidgets('turn the volume of music on every page at a desk', (tester) async {
      final ctx = TestContext(tester, songAnswers);
      await ctx.start(window: _window);
      await ctx.playSongs(1);
      await ctx.back();

      await ctx.press([_minus, LogicalKeyboardKey.numpadSubtract]);
      expect(levelOf(ctx), 90);
      expect(find.text('Volume 90%'), findsOneWidget);
      await ctx.press([_plus]);
      expect(levelOf(ctx), 95);
      await ctx.hold(_minus);
      expect(levelOf(ctx), 80);
      await ctx.press([LogicalKeyboardKey.equal]);
      expect(levelOf(ctx), 85);
      await tester.sendKeyEvent(LogicalKeyboardKey.add, physicalKey: PhysicalKeyboardKey.equal);

      expect(levelOf(ctx), 90);
      await ctx.finish();
    });

    testWidgets('are for a video too, also behind a menu', (tester) async {
      final ctx = await play(tester);

      await ctx.press([_minus]);
      expect(levelOf(ctx), 95);
      await ctx.press([_tab, _tab, enterKey]);
      expect(ModalRoute.of(tester.element(find.byType(PlayerScreen)))!.isCurrent, isFalse);
      await ctx.press([_minus]);

      expect(levelOf(ctx), 90);
      await ctx.finish();
    });
  });

  testWidgets('a TV has keys of its own for that, and up and down stay what they are', (tester) async {
    final ctx = await play(tester, window: null);
    await ctx.settle(controlsTimeout);

    await ctx.press([_plus, _minus]);
    expect(find.byType(PlayerControls), findsNothing);
    await ctx.press([_tab]);
    expect(find.byType(PlayerControls), findsNothing);
    await ctx.press([up]);

    expect(isOnLine(tester), isTrue);
    expect(levelOf(ctx), PlaybackVolume.highest);
    expect(ctx.platform.player.sessions.single.log.where((entry) => entry.startsWith('volume')), isEmpty);
    await ctx.finish();
  });
}
