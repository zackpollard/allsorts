import 'package:client/components/option_menu.dart';
import 'package:client/components/way_back.dart';
import 'package:client/icons.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/player/hand_buttons.dart';
import 'package:client/screens/player/seek_bubble.dart';
import 'package:client/screens/player/timeline.dart';
import 'package:client/screens/player/video_hand.dart';
import 'package:client/screens/player/video_subtitles.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'episodes.dart';
import 'harness.dart';

const _upright = Size(390, 844);

void main() {
  final video = find.byKey(const ValueKey('video'));

  Future<TestContext> watch(WidgetTester tester, {bool isGoingSmall = true, bool hasWindow = true}) async {
    final ctx = TestContext(tester, newSeriesAnswers());
    ctx.platform.whileHidden = WhileHidden.music;
    await ctx.start(phone: _upright);
    if (!hasWindow) {
      ctx.platform.smallWindow = null;
    }
    ctx.services.preferences.isGoingSmall.value = isGoingSmall;
    await ctx.play(newEpisode(1));
    await ctx.settle();
    return ctx;
  }

  Future<void> resize(TestContext ctx, Size size) async {
    ctx.tester.view.physicalSize = size;
    await ctx.settle();
  }

  Future<void> tap(TestContext ctx, IconData icon) async {
    await ctx.fingers.tap(ctx.tester.getCenter(find.byIcon(icon).first));
    await ctx.settle();
  }

  testWidgets('whoever leaves the app takes the picture along, and comes back to the same page', (tester) async {
    final ctx = await watch(tester);
    final window = ctx.platform.smallWindow!;
    expect(window.offered!.aspectRatio, closeTo(16 / 9, 0.01));
    final surface = tester.element(video);

    window.leave();
    await resize(ctx, const Size(240, 135));

    expect(tester.getRect(video), Offset.zero & const Size(240, 135));
    expect(find.byType(VideoSubtitles), findsOneWidget);
    expect([
      find.byType(Timeline),
      find.byType(HandButton),
      find.byType(BackArrow),
      find.byType(VideoHand),
    ], everyElement(findsNothing));
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.playing);

    window.isOn.value = false;
    await resize(ctx, _upright);
    expect([find.byType(Timeline), find.text('Queue'), find.byType(VideoHand)], everyElement(findsOneWidget));
    expect(tester.element(video), surface);
    expect(ctx.platform.player.sessions, hasLength(1));
    await ctx.finish();
  });

  testWidgets('a menu over the video goes, because the window has no room for it', (tester) async {
    final ctx = await watch(tester);
    final menu = find.byWidgetPredicate((widget) => widget is OptionList);
    await tap(ctx, AppIcons.speed);
    expect(menu, findsOneWidget);

    ctx.platform.smallWindow!.leave();
    await resize(ctx, const Size(240, 135));

    expect(menu, findsNothing);
    expect(video, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('nothing is taken along that stands still, or once the video is left', (tester) async {
    final ctx = await watch(tester);
    final window = ctx.platform.smallWindow!;

    await tap(ctx, AppIcons.pause);
    expect(window.offered, isNull);
    await tap(ctx, AppIcons.play);
    expect(window.offered, isNotNull);

    await tap(ctx, AppIcons.back);
    await ctx.settleMessages();
    await ctx.settle();
    expect(window.offered, isNull);
    await ctx.finish();
  });

  testWidgets('what a finger was doing to the video ends there, and the bars stay', (tester) async {
    final ctx = await watch(tester);
    final window = ctx.platform.smallWindow!;
    final playback = ctx.session.player.playback;
    final middle = tester.getCenter(video);

    var finger = await tester.startGesture(middle);
    await tester.pump(const Duration(seconds: 1));
    expect(playback.state.value.speed, 2);
    window.leave();
    await resize(ctx, const Size(240, 135));
    expect(playback.state.value.speed, 1);
    expect(ctx.platform.screenCare!.hasBars, isTrue);
    await finger.up();
    window.isOn.value = false;
    await resize(ctx, _upright);

    finger = await tester.startGesture(middle);
    await finger.moveBy(const Offset(30, 0));
    await finger.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(find.byType(SeekBubble), findsOneWidget);
    window.leave();
    await resize(ctx, const Size(240, 135));
    await finger.up();
    window.isOn.value = false;
    await resize(ctx, _upright);
    expect(find.byType(SeekBubble), findsNothing);
    expect(ctx.platform.player.sessions.last.log.where((line) => line.startsWith('seek')), isEmpty);
    await ctx.finish();
  });

  testWidgets('the window keeps its shape when the video is paused in there', (tester) async {
    final ctx = await watch(tester);
    final window = ctx.platform.smallWindow!..leave();
    await ctx.settle();

    await ctx.session.player.pause();
    await ctx.settle();
    expect(window.offered, isNotNull);

    window.isOn.value = false;
    await ctx.settle();
    expect(window.offered, isNull);
    await ctx.finish();
  });

  testWidgets('whoever wants none by itself still has the button', (tester) async {
    final ctx = await watch(tester, isGoingSmall: false);
    final window = ctx.platform.smallWindow!;
    expect(window.offered, isNull);

    await tap(ctx, AppIcons.smallWindow);
    expect(window.isOn.value, isTrue);
    expect(window.offered, isNotNull);
    window.isOn.value = false;
    await ctx.settle();
    expect(window.offered, isNull);

    ctx.services.preferences.isGoingSmall.value = true;
    expect(window.offered, isNotNull, reason: 'also in the middle of a video');
    await ctx.finish();
  });

  testWidgets('a device that lets nobody in says so', (tester) async {
    final ctx = await watch(tester);
    ctx.platform.smallWindow!.isAllowed = false;

    await tap(ctx, AppIcons.smallWindow);

    expect(find.textContaining('have a small window'), findsOneWidget);
    expect(find.byType(Timeline), findsOneWidget);
    await ctx.settle(const Duration(seconds: 5));
    await ctx.finish();
  });

  testWidgets('nobody is asked who they are while it plays in there, and after that the video waits', (tester) async {
    final ctx = await watch(tester);
    final accounts = ctx.services.accounts;
    final watching = ctx.session.player.playback;
    await accounts.update(ctx.session.account, (known) => known.copyWith(pin: () => '1234', isPinAlwaysAsked: true));

    final window = ctx.platform.smallWindow!..leave();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(hours: 1));
    window.isOn.value = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await ctx.settle();
    expect(accounts.question.value, isNull);
    expect(watching.state.value.phase, PlaybackPhase.playing);

    window.leave();
    await ctx.settle();
    window.isOn.value = false;
    hideApp(tester);
    await tester.pump(const Duration(hours: 1));
    showApp(tester);
    await ctx.settle();
    expect(accounts.question.value, WatcherQuestion.pin);
    expect(window.offered, isNull);

    await accounts.activate(accounts.active.value);
    await ctx.settle();
    expect(find.byType(Timeline), findsOneWidget);
    expect(watching.state.value.phase, isNot(PlaybackPhase.playing));
    await ctx.finish();
  });

  testWidgets('without such a window there is no button', (tester) async {
    final ctx = await watch(tester, hasWindow: false);

    expect(find.byIcon(AppIcons.smallWindow), findsNothing);
    expect(find.byIcon(AppIcons.fullScreen), findsOneWidget);
    await ctx.finish();
  });
}
