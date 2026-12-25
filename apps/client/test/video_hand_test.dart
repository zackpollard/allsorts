import 'package:client/components/load_view.dart';
import 'package:client/components/way_back.dart';
import 'package:client/icons.dart';
import 'package:client/screens/player/hand_buttons.dart';
import 'package:client/screens/player/seek_bubble.dart';
import 'package:client/screens/player/video_hand.dart';
import 'package:client/screens/player/video_lock.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'episodes.dart';
import 'fingers.dart';
import 'harness.dart';
import 'live_tv_server.dart';

const _upright = Size(390, 844);
const _lying = Size(844, 390);
const _start = Duration(minutes: 5);

void main() {
  Future<TestContext> watch(WidgetTester tester, {Size phone = _lying, bool hasLevelPulls = true}) async {
    final ctx = TestContext(tester, newSeriesAnswers());
    await ctx.start(phone: phone);
    ctx.services.preferences.hasLevelPulls.value = hasLevelPulls;
    await ctx.play(newEpisode(1));
    ctx.platform.player.sessions.last.position = _start;
    await ctx.settle(const Duration(seconds: 1));
    return ctx;
  }

  Rect picture(TestContext ctx) => ctx.tester.getRect(find.byKey(const ValueKey('video')));

  /// So far from the left and from the top of the picture, both from 0 to 1.
  Offset at(TestContext ctx, double across, [double down = 0.3]) =>
      Alignment(across * 2 - 1, down * 2 - 1).withinRect(picture(ctx));

  Future<void> tap(TestContext ctx, Offset place, {int times = 1}) async {
    for (var i = 0; i < times; i++) {
      await ctx.fingers.tap(place);
      await ctx.tester.pump(const Duration(milliseconds: 100));
    }
  }

  bool hasControls(TestContext ctx) => find.byType(BackArrow).hitTestable().evaluate().isNotEmpty;

  /// Without them the whole picture is free.
  Future<void> hideControls(TestContext ctx) async {
    await tap(ctx, at(ctx, 0.5));
    await ctx.settle(const Duration(milliseconds: 500));
    expect(hasControls(ctx), isFalse);
  }

  PlaybackPhase phase(TestContext ctx) => ctx.session.player.playback.state.value.phase;

  /// What the taps add up to.
  Duration? sum(TestContext ctx) => ctx.tester
      .widgetList<SkipSign>(find.descendant(of: find.byType(VideoHand), matching: find.byType(SkipSign)))
      .singleOrNull
      ?.length;

  Iterable<String> did(TestContext ctx, String what) =>
      ctx.platform.player.sessions.last.log.where((line) => line.startsWith(what));

  /// Goes on with the finger that came down at [from], to so far beside that for each of [ways].
  Future<void> goOn(TestContext ctx, TestGesture finger, Offset from, List<double> ways) async {
    for (final by in ways) {
      await finger.moveTo(from + Offset(by, 0));
      await ctx.tester.pump(const Duration(milliseconds: 40));
    }
  }

  group('a tap', () {
    testWidgets('shows the controls at once, and hides them once it is no double tap', (tester) async {
      final ctx = await watch(tester);
      await tap(ctx, at(ctx, 0.5));
      expect(hasControls(ctx), isTrue);
      await ctx.settle(const Duration(milliseconds: 500));
      expect(hasControls(ctx), isFalse);

      await ctx.fingers.tap(at(ctx, 0.5));
      await tester.pump();

      expect(find.byType(BackArrow), findsOneWidget);
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });
  });

  group('two taps', () {
    testWidgets('at the right go on, and each further one adds to that', (tester) async {
      final ctx = await watch(tester);
      await hideControls(ctx);

      await tap(ctx, at(ctx, 0.9), times: 2);
      expect(sum(ctx), const Duration(seconds: 30));
      await tap(ctx, at(ctx, 0.9), times: 2);
      expect(sum(ctx), const Duration(seconds: 90));
      await ctx.settle(const Duration(seconds: 2));

      expect(did(ctx, 'seek'), ['seek 390']);
      expect(sum(ctx), isNull);
      await ctx.finish();
    });

    testWidgets('leave the picture as free as it was', (tester) async {
      final ctx = await watch(tester);
      await hideControls(ctx);

      await tap(ctx, at(ctx, 0.9), times: 2);
      await ctx.settle(const Duration(milliseconds: 400));

      expect(sum(ctx), const Duration(seconds: 30));
      expect(find.byType(BackArrow), findsNothing);
      await ctx.settle(const Duration(seconds: 1));
      expect(did(ctx, 'seek'), ['seek 330']);
      expect(find.byType(BackArrow), findsNothing);
      await ctx.finish();
    });

    testWidgets('at the left go back, and leave the controls there that were there', (tester) async {
      final ctx = await watch(tester);
      expect(hasControls(ctx), isTrue);

      await tap(ctx, at(ctx, 0.1), times: 2);
      await ctx.settle(const Duration(seconds: 1));

      expect(did(ctx, 'seek'), ['seek 290']);
      expect(hasControls(ctx), isTrue);
      await ctx.finish();
    });

    testWidgets('in the middle pause it, and let it go on', (tester) async {
      final ctx = await watch(tester);
      await hideControls(ctx);

      await tap(ctx, at(ctx, 0.5), times: 2);
      await ctx.settle();
      expect(phase(ctx), PlaybackPhase.paused);
      await ctx.settle(const Duration(seconds: 1));
      await tap(ctx, at(ctx, 0.5), times: 2);
      await ctx.settle();

      expect(phase(ctx), PlaybackPhase.playing);
      expect(did(ctx, 'seek'), isEmpty);
      await ctx.finish();
    });

    testWidgets('on two sides are two taps', (tester) async {
      final ctx = await watch(tester);
      await hideControls(ctx);

      await tap(ctx, at(ctx, 0.1));
      await tap(ctx, at(ctx, 0.9));
      await ctx.settle(const Duration(seconds: 1));

      expect(did(ctx, 'seek'), isEmpty);
      expect(hasControls(ctx), isFalse, reason: 'the first shows them, and the second hides them');
      await ctx.finish();
    });

    testWidgets('never press what the first of them brought', (tester) async {
      final ctx = await watch(tester);
      final button = tester.getCenter(find.byIcon(AppIcons.fitScreen));
      await hideControls(ctx);

      await tap(ctx, button, times: 2);
      await ctx.settle(const Duration(seconds: 1));

      expect(ctx.services.preferences.pictureShape.value, PictureShape.fit);
      expect(did(ctx, 'seek'), ['seek 330']);
      await ctx.finish();
    });
  });

  group('a pull to the side', () {
    testWidgets('goes a minute and a half for the whole width, and shows the place on the line', (tester) async {
      final ctx = await watch(tester);
      await hideControls(ctx);
      final from = at(ctx, 0.3);
      // It counts from where it was a pull.
      final to = from + Offset(picture(ctx).width / 3 + 2 * kPanSlop, 0);

      await ctx.fingers.pull(
        from,
        to,
        meanwhile: () async {
          expect(tester.widget<SeekBubble>(find.byType(SeekBubble)).place.inSeconds, inInclusiveRange(325, 336));
          expect(did(ctx, 'seek'), isEmpty, reason: 'the video goes on until the finger lets go');
        },
      );
      await ctx.settle();

      expect(did(ctx, 'seek'), hasLength(1));
      expect(ctx.session.player.playback.position.value.inSeconds, inInclusiveRange(325, 337));
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('that comes back to where it began changes nothing', (tester) async {
      final ctx = await watch(tester);
      final finger = await tester.startGesture(at(ctx, 0.3));
      for (final by in const [40.0, 200.0, 100.0, 42.0]) {
        await finger.moveTo(at(ctx, 0.3) + Offset(by, 0));
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.byType(SeekBubble), findsOneWidget);
      await finger.up();
      await ctx.settle();

      expect(did(ctx, 'seek'), isEmpty);
      expect(find.byType(SeekBubble), findsNothing);
      await ctx.finish();
    });

    testWidgets('can be felt when it comes back to where it began, once for each time', (tester) async {
      final felt = feel(tester);
      final ctx = await watch(tester);
      final from = at(ctx, 0.3);
      final finger = await tester.startGesture(from);
      await goOn(ctx, finger, from, const [40, 45, 200]);
      expect(felt, isEmpty, reason: 'it has only just begun');

      await goOn(ctx, finger, from, const [44, 42]);
      expect(felt, ['HapticFeedbackType.selectionClick']);
      await goOn(ctx, finger, from, const [200, 42]);
      expect(felt, hasLength(2));
      await finger.up();
      await ctx.finish();
    });

    testWidgets('goes on from where taps have led to, and back there', (tester) async {
      for (final (to, place) in const [(0.4, 429), (0.3, 420)]) {
        final ctx = await watch(tester);
        await tap(ctx, at(ctx, 0.9), times: 5);
        expect(sum(ctx), const Duration(seconds: 120));
        final from = at(ctx, 0.3);
        final finger = await tester.startGesture(from);
        await goOn(ctx, finger, from, const [40, 200]);
        // It counts from where it was a pull.
        await goOn(ctx, finger, from, [40 + picture(ctx).width * (to - 0.3)]);
        await finger.up();
        await ctx.settle();

        expect(did(ctx, 'seek'), ['seek $place']);
        await ctx.finish();
      }
    });

    testWidgets('that ends without a jump still goes where taps have led to', (tester) async {
      final ctx = await watch(tester);
      await tap(ctx, at(ctx, 0.9), times: 5);
      final from = at(ctx, 0.3);
      final finger = await tester.startGesture(from);
      await goOn(ctx, finger, from, const [40, 200]);
      await finger.cancel();
      await ctx.settle();

      expect(did(ctx, 'seek'), ['seek 420']);
      await ctx.finish();
    });

    testWidgets('is over when the next video begins', (tester) async {
      final ctx = await watch(tester);
      final from = at(ctx, 0.3);
      final finger = await tester.startGesture(from);
      await goOn(ctx, finger, from, const [40, 200]);
      expect(find.byType(SeekBubble), findsOneWidget);

      await ctx.session.player.next();
      await ctx.settle();
      expect(ctx.session.player.playback.state.value.item?.id, 'e2');
      expect(find.byType(SeekBubble), findsNothing);
      await goOn(ctx, finger, from, const [204, 260]);
      expect(find.byType(SeekBubble), findsNothing);
      await finger.up();
      await ctx.settle();

      expect(did(ctx, 'seek'), isEmpty);
      await ctx.finish();
    });

    testWidgets('shows the place on a picture that has the controls below it', (tester) async {
      final ctx = await watch(tester, phone: _upright);
      final arrow = find.byType(BackArrow);
      expect(arrow, findsOneWidget);

      await ctx.fingers.pull(
        at(ctx, 0.3),
        at(ctx, 0.8),
        meanwhile: () async {
          final bubble = tester.getRect(find.byType(SeekBubble));
          expect(picture(ctx).expandToInclude(bubble), picture(ctx));
          expect(arrow.hitTestable(), findsNothing);
        },
      );
      await ctx.settle();

      expect(did(ctx, 'seek'), hasLength(1));
      expect(find.byType(SeekBubble), findsNothing);
      await ctx.finish();
    });

    testWidgets('from the edge of the screen is for the system', (tester) async {
      final ctx = await watch(tester);
      final page = picture(ctx);

      await ctx.fingers.pull(Offset(page.center.dx, 20), Offset(page.center.dx + 300, 20));
      for (final (from, to) in [(page.right - 10, 400.0), (10.0, 400.0)]) {
        await ctx.fingers.pull(Offset(from, 200), Offset(to, 200));
        await ctx.settle();
        expect(did(ctx, 'seek'), isEmpty);
      }

      await ctx.settleMessages();
      await ctx.settle();
      expect(find.byType(PlayerScreen), findsNothing, reason: 'at the left that is the way back');
      await ctx.finish();
    });

    testWidgets('ends without a jump when another finger comes down, or the system takes it away', (tester) async {
      final ctx = await watch(tester);
      for (final end in <Future<void> Function(TestGesture finger)>[
        (finger) async {
          final other = await tester.startGesture(at(ctx, 0.9), pointer: 9);
          await finger.moveBy(const Offset(100, 0));
          await other.up();
          await finger.up();
        },
        (finger) => finger.cancel(),
      ]) {
        final finger = await tester.startGesture(at(ctx, 0.3));
        for (var i = 0; i < 4; i++) {
          await finger.moveBy(const Offset(50, 0));
          await tester.pump(const Duration(milliseconds: 40));
        }
        expect(find.byType(SeekBubble), findsOneWidget);
        await end(finger);
        await ctx.settle(const Duration(seconds: 1));
        expect(find.byType(SeekBubble), findsNothing);
      }

      expect(did(ctx, 'seek'), isEmpty);
      await ctx.finish();
    });

    testWidgets('leads no further than live', (tester) async {
      final server = LiveTvServer(tester);
      final ctx = server.context;
      ctx.platform.relay = FakeRelay();
      await ctx.start(phone: _lying);
      await ctx.play(newChannel(2));
      ctx.platform.player.sessions.last.position = const Duration(minutes: 2);
      await ctx.settle();

      await ctx.fingers.pull(
        at(ctx, 0.7),
        at(ctx, 0.2),
        meanwhile: () async => expect(find.textContaining('behind live'), findsWidgets),
      );
      await ctx.settle(const Duration(seconds: 1));
      expect(ctx.session.player.playback.isBehind, isTrue);
      await ctx.fingers.pull(
        at(ctx, 0.2),
        at(ctx, 0.95),
        meanwhile: () async {
          expect(tester.widget<SeekBubble>(find.byType(SeekBubble)).isLive, isTrue);
        },
      );
      await ctx.settle(const Duration(seconds: 1));

      expect(ctx.session.player.playback.isBehind, isFalse);
      await ctx.finish();
    });
  });

  group('a pull up or down', () {
    testWidgets('makes it brighter at the left, until someone leaves the video', (tester) async {
      final ctx = await watch(tester);
      final care = ctx.platform.screenCare!;

      await ctx.fingers.pull(at(ctx, 0.2, 0.7), at(ctx, 0.2, 0.2));
      expect(care.brightness, greaterThan(0.7));
      expect(find.byType(HandSign), findsOneWidget);
      await ctx.settle();
      expect(did(ctx, 'seek'), isEmpty);

      await ctx.session.player.stop();
      await ctx.settle(const Duration(seconds: 1));
      expect(care.brightness, isNull);
      await ctx.finish();
    });

    testWidgets('makes it louder at the right, and nothing goes beyond its ends', (tester) async {
      final ctx = await watch(tester);
      final care = ctx.platform.screenCare!;

      await ctx.fingers.pull(at(ctx, 0.8, 0.3), at(ctx, 0.8, 0.6));
      expect(care.volume!.level, inExclusiveRange(0, 0.4));
      await ctx.fingers.pull(at(ctx, 0.8, 0.3), at(ctx, 0.8, 0.99));
      expect(care.volume!.level, 0);

      expect(find.byIcon(AppIcons.muted), findsOneWidget);
      expect(care.brightness, isNull);
      await ctx.finish();
    });

    testWidgets('does nothing where that is switched off, held upright, or not for apps to say', (tester) async {
      Future<(double?, double)> pullIn(TestContext ctx) async {
        final care = ctx.platform.screenCare!;
        final volume = care.volume ?? FakeVolume();
        for (final across in const [0.2, 0.8]) {
          await ctx.fingers.pull(at(ctx, across, 0.7), at(ctx, across, 0.3));
          await ctx.settle();
        }
        final levels = (care.brightness, volume.level);
        await ctx.finish();
        return levels;
      }

      expect(await pullIn(await watch(tester, hasLevelPulls: false)), (null, 0.5));
      expect(await pullIn(await watch(tester, phone: _upright)), (null, 0.5));
      final iPhone = await watch(tester);
      iPhone.platform.screenCare!.volume = null;
      await tap(iPhone, at(iPhone, 0.5));
      expect((await pullIn(iPhone)).$1, greaterThan(0.6));
    });
  });

  group('holding', () {
    testWidgets('plays at double speed until the finger lets go', (tester) async {
      final ctx = await watch(tester);
      final finger = await tester.startGesture(at(ctx, 0.3));
      await tester.pump(kLongPressTimeout + kPressTimeout);
      await tester.pump();

      expect(ctx.session.player.playback.state.value.speed, 2);
      expect(find.text('2×'), findsOneWidget);
      await finger.up();
      await ctx.settle();

      expect(ctx.session.player.playback.state.value.speed, 1);
      expect(find.text('2×'), findsNothing);
      await ctx.finish();
    });

    testWidgets('does nothing to a video that stands still', (tester) async {
      final ctx = await watch(tester);
      await ctx.session.player.pause();
      await ctx.settle();
      await ctx.fingers.hold(at(ctx, 0.3));
      expect(did(ctx, 'speed 2'), isEmpty);
      expect(phase(ctx), PlaybackPhase.paused);
      await ctx.finish();
    });

    testWidgets('does nothing to a channel, which cannot be ahead of itself', (tester) async {
      final ctx = LiveTvServer(tester).context;
      await ctx.start(phone: _lying);
      await ctx.play(newChannel(2));
      await ctx.settle();

      await ctx.fingers.hold(at(ctx, 0.3));
      await ctx.settle();

      expect(did(ctx, 'speed 2'), isEmpty);
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });
  });

  group('two fingers', () {
    testWidgets('apart fill the screen, and together fit the picture', (tester) async {
      final ctx = await watch(tester);
      PictureShape shape() => ctx.services.preferences.pictureShape.value;

      await ctx.fingers.pinch(at(ctx, 0.3), scale: 1.6);
      await tester.pump();
      expect(shape(), PictureShape.zoom);
      expect(find.text('Fill the screen, cutting off the edges'), findsOneWidget);
      await ctx.fingers.pinch(at(ctx, 0.3), scale: 0.5);
      await ctx.settle();
      expect(shape(), PictureShape.fit);

      await ctx.fingers.pinch(at(ctx, 0.3), scale: 1.05);
      await ctx.settle();
      expect(shape(), PictureShape.fit);
      expect(did(ctx, 'seek'), isEmpty);
      expect(ctx.platform.screenCare!.brightness, isNull);
      await ctx.finish();
    });
  });

  group('locked', () {
    final sign = find.text('Hold to unlock');

    Future<TestContext> lock(WidgetTester tester) async {
      final ctx = await watch(tester);
      await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.lockOpen)));
      await tester.pump();
      expect(sign, findsOneWidget);
      await ctx.settle(const Duration(seconds: 2));
      expect([find.byType(BackArrow), sign], everyElement(findsNothing));
      return ctx;
    }

    testWidgets('no touch does anything but to say how that ends', (tester) async {
      final ctx = await lock(tester);

      await tap(ctx, at(ctx, 0.9), times: 2);
      expect(sign, findsOneWidget);
      await ctx.fingers.pull(at(ctx, 0.3), at(ctx, 0.8));
      await ctx.fingers.pull(at(ctx, 0.2, 0.7), at(ctx, 0.2, 0.3));
      await ctx.fingers.pinch(at(ctx, 0.5), scale: 1.6);
      await ctx.settle(const Duration(seconds: 2));

      expect(did(ctx, 'seek'), isEmpty);
      expect(ctx.platform.screenCare!.brightness, isNull);
      expect(ctx.services.preferences.pictureShape.value, PictureShape.fit);
      expect([find.byType(BackArrow), sign], everyElement(findsNothing));
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('no key does anything either', (tester) async {
      final ctx = await lock(tester);
      ctx.platform.atHand.value = (touch: true, pointer: false, keyboard: true);
      await ctx.settle();

      for (final key in [
        select,
        right,
        down,
        LogicalKeyboardKey.mediaTrackNext,
        LogicalKeyboardKey.mediaStop,
        LogicalKeyboardKey.tab,
      ]) {
        await sendKey(tester, key);
        await tester.pump();
        expect(sign, findsOneWidget, reason: key.debugName);
        await ctx.settle(const Duration(milliseconds: 1300));
        expect([find.byType(BackArrow), sign], everyElement(findsNothing));
      }

      expect(did(ctx, 'seek'), isEmpty);
      expect(phase(ctx), PlaybackPhase.playing);
      expect(ctx.session.player.state.value.item?.id, 'e1');
      expect(find.byType(VideoLock), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a channel stays, whatever number is typed', (tester) async {
      final ctx = LiveTvServer(tester).context;
      await ctx.start(phone: _lying);
      await ctx.play(newChannel(2));
      await ctx.settle();
      await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.lockOpen)));
      await ctx.settle(const Duration(seconds: 2));

      for (final key in [LogicalKeyboardKey.digit3, LogicalKeyboardKey.channelUp]) {
        await sendKey(tester, key);
        await tester.pump();
        expect(sign, findsOneWidget);
        await ctx.settle(const Duration(seconds: 4));
      }

      expect(ctx.session.watch.channel.value?.name, 'Channel 2');
      await ctx.finish();
    });

    testWidgets('holding it anywhere ends that, and brings the controls back', (tester) async {
      final ctx = await lock(tester);

      await ctx.fingers.hold(at(ctx, 0.3));
      await ctx.settle();

      expect(find.byType(VideoLock), findsNothing);
      expect(hasControls(ctx), isTrue);
      expect(did(ctx, 'speed 2'), isEmpty);
      await ctx.finish();
    });

    testWidgets('Back stays on the video, and says how that ends', (tester) async {
      final ctx = await lock(tester);

      await tester.binding.handlePopRoute();
      await tester.pump();

      expect([find.byType(PlayerScreen), sign], everyElement(findsOneWidget));
      await ctx.settle(const Duration(seconds: 2));
      await ctx.finish();
    });

    testWidgets('what has to be answered unlocks it', (tester) async {
      final ctx = await lock(tester);

      ctx.server.answers['POST /Items/e2/PlaybackInfo'] = 500;
      await ctx.session.player.next();
      await ctx.settle();

      expect(find.byType(ErrorPanel), findsOneWidget);
      expect(find.byType(VideoLock), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('a mouse clicks to pause, and does none of this', (tester) async {
    final ctx = TestContext(tester, newSeriesAnswers());
    await ctx.start(window: const Size(1280, 800));
    await ctx.play(newEpisode(1));
    await ctx.settle();
    final mouse = await tester.startGesture(const Offset(300, 300), kind: PointerDeviceKind.mouse);
    await mouse.moveBy(const Offset(400, 0));
    await tester.pump();
    await mouse.up();
    await ctx.settle();

    expect(did(ctx, 'seek'), isEmpty);
    expect(find.byType(SeekBubble), findsNothing);
    await ctx.finish();
  });
}
