import 'package:client/components/button_tiles.dart';
import 'package:client/components/hand_button.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/row_list.dart';
import 'package:client/components/sheet.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/player/hand_buttons.dart';
import 'package:client/screens/player/hand_controls.dart';
import 'package:client/screens/player/playback_info.dart';
import 'package:client/screens/player/seek_bubble.dart';
import 'package:client/screens/player/subtitle_timing.dart';
import 'package:client/screens/player/timeline.dart';
import 'package:client/screens/player_controls.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'episodes.dart';
import 'fingers.dart';
import 'harness.dart';
import 'live_tv_server.dart';

const _upright = Size(390, 844);
const _lying = Size(844, 390);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

/// Longer than the controls stay on a picture that nobody touches.
const _calm = Duration(seconds: 7);

void main() {
  final video = find.byKey(const ValueKey('video'));

  Finder button(IconData icon) => find.ancestor(of: find.byIcon(icon), matching: find.byType(HandButton));

  Finder skip({required bool isForward}) =>
      find.byWidgetPredicate((widget) => widget is SkipSign && widget.isForward == isForward);

  Future<TestContext> watch(
    WidgetTester tester, {
    Size? phone = _upright,
    Size? window,
    EdgeInsets edges = EdgeInsets.zero,
    double textScale = 1,
  }) async {
    final ctx = TestContext(tester, newSeriesAnswers());
    await ctx.start(phone: phone, window: window, edges: edges, textScale: textScale);
    await ctx.play(newEpisode(1));
    expect(find.byType(PlayerScreen), findsOneWidget);
    return ctx;
  }

  Future<void> tap(TestContext ctx, Finder target) async {
    await ctx.fingers.tap(ctx.tester.getCenter(target));
    await ctx.settle();
  }

  PlaybackPhase phase(TestContext ctx) => ctx.session.player.playback.state.value.phase;

  double shine(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.ancestor(of: find.byType(Timeline), matching: find.byType(AnimatedOpacity)).first)
      .opacity;

  group('on a phone held upright', () {
    testWidgets('everything stands below the picture, in the order in which it is wanted', (tester) async {
      final ctx = await watch(tester, edges: _edges);

      final picture = tester.getRect(video);
      expect(picture, const Rect.fromLTWH(0, 47, 390, 219.375));
      final column = [
        find.text('Episode 1'),
        find.textContaining('The Series · S1 E1'),
        find.byType(Timeline),
        button(AppIcons.pause),
        find.widgetWithText(ButtonTile, 'Subtitles'),
        find.text('Queue'),
        find.text('2. Episode 2'),
      ].map((part) => tester.getRect(part).top).toList();
      expect(column.first, greaterThan(picture.bottom));
      expect(column, orderedEquals([...column]..sort()));
      final line = [
        button(AppIcons.previous),
        skip(isForward: false),
        button(AppIcons.pause),
        skip(isForward: true),
        button(AppIcons.next),
      ].map((part) => tester.getCenter(part).dx).toList();
      expect(line, orderedEquals([...line]..sort()));
      expect(tester.widgetList<ButtonTile>(find.byType(ButtonTile)).map((tile) => tile.label), [
        'Audio',
        'Subtitles',
        'Speed',
        'More',
      ]);
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('the ones on the picture go, and the others stay and shine less', (tester) async {
      final ctx = await watch(tester);
      expect(find.byType(BackArrow), findsOneWidget);
      expect(shine(tester), 1);

      await ctx.settle(_calm);

      expect(find.byType(BackArrow), findsNothing);
      expect(shine(tester), lessThan(0.5));
      await ctx.finish();
    });

    testWidgets('the playback information is there to be read, so it stays as bright as it was', (tester) async {
      final ctx = await watch(tester);
      await tap(ctx, find.widgetWithText(ButtonTile, 'More'));
      await ctx.choose('Playback information');
      await ctx.back();
      await ctx.settle(_calm);

      expect(find.byType(BackArrow), findsNothing);
      expect(find.byType(PlaybackInfo), findsOneWidget);
      expect(shine(tester), 1);
      await ctx.finish();
    });

    testWidgets('a tap on one that shines less does what it says at once', (tester) async {
      final ctx = await watch(tester);
      await ctx.settle(_calm);

      await tap(ctx, button(AppIcons.pause));

      expect(phase(ctx), PlaybackPhase.paused);
      expect(shine(tester), 1);
      await ctx.settle(_calm);
      expect(shine(tester), 1, reason: 'nobody watches a picture that stands still');
      await ctx.finish();
    });

    testWidgets('a tap on the picture shows and hides what is on it, and never pauses', (tester) async {
      final ctx = await watch(tester);

      for (final isShown in [false, true]) {
        await tap(ctx, video);
        expect(find.byType(BackArrow).evaluate().isNotEmpty, isShown);
      }

      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('one goes back and on by the lengths of the server', (tester) async {
      final ctx = await watch(tester);
      ctx.platform.player.sessions.last.position = const Duration(minutes: 5);
      await ctx.settle();

      await tap(ctx, skip(isForward: true));
      await ctx.settle(const Duration(seconds: 1));
      await tap(ctx, skip(isForward: false));
      await ctx.settle(const Duration(seconds: 1));

      expect(ctx.platform.player.sessions.last.log.where((line) => line.startsWith('seek')), ['seek 330', 'seek 320']);
      await ctx.finish();
    });

    testWidgets('a tap in the queue plays that, and holding it says what else there is', (tester) async {
      final ctx = await watch(tester);
      final row = find.text('2. Episode 2');

      await ctx.fingers.hold(tester.getCenter(row));
      await ctx.settle();
      expect(ctx.choices, ['Play', 'Play next', 'Take out of the queue']);
      await ctx.settle(doublePressDelay);
      await ctx.fingers.tap(const Offset(195, 100));
      await ctx.settleMessages();
      await ctx.settle();
      expect(ctx.session.player.state.value.item?.name, 'Episode 1');
      await ctx.settle(doublePressDelay);
      await tap(ctx, row);

      expect(ctx.session.player.state.value.item?.name, 'Episode 2');
      expect(find.text('Queue'), findsNothing, reason: 'nothing comes after it');
      await ctx.finish();
    });

    testWidgets('what else there is to do is under More', (tester) async {
      final ctx = await watch(tester);

      await tap(ctx, find.widgetWithText(ButtonTile, 'More'));

      expect(ctx.choices.take(2), ['Chapters', 'Add to favourites']);
      await ctx.finish();
    });

    testWidgets('a menu begins below the picture, which stays in sight', (tester) async {
      final ctx = await watch(tester);
      final picture = tester.getRect(video);
      final menu = find.byWidgetPredicate((widget) => widget is OptionList);

      await tap(ctx, find.widgetWithText(ButtonTile, 'Speed'));

      final sheet = tester.getRect(menu);
      expect(sheet.top, greaterThan(picture.bottom));
      expect(sheet.bottom, 844);
      await ctx.fingers.tap(picture.center);
      await ctx.settleMessages();
      await ctx.settle();
      expect(menu, findsNothing, reason: 'a tap beside it closes it');
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('subtitles are moved in time on a sheet, while one sees and hears them', (tester) async {
      final ctx = await watch(tester);
      final playback = ctx.session.player.playback;
      adjustSubtitleTiming(tester.element(find.byType(Timeline)), playback).ignore();
      await ctx.settle();
      final box = tester.getRect(find.byType(SheetPage));
      expect(box.bottom, 844);
      expect(tester.getRect(find.text('Subtitle timing')).top, greaterThan(tester.getRect(video).bottom));

      await tap(ctx, find.byIcon(AppIcons.arrowRight).last);
      await tap(ctx, find.byIcon(AppIcons.rewind).last);

      expect(playback.subtitleOffset.value, const Duration(milliseconds: 400));
      expect(find.text('0.4 s earlier'), findsOneWidget);
      expect(phase(ctx), PlaybackPhase.playing);
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('with very large texts all buttons can be read', (tester) async {
      final ctx = await watch(tester, textScale: 1.3);

      final tiles = [for (final tile in find.byType(ButtonTile).evaluate()) tester.getRect(find.byWidget(tile.widget))];
      expect(tiles, hasLength(4));
      expect(tiles.map((tile) => tile.top).toSet().length, lessThanOrEqualTo(2));
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('they stay on the picture while they are read aloud, and the line goes in steps', (tester) async {
      final handle = tester.ensureSemantics();
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        accessibleNavigation: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final ctx = await watch(tester);
      ctx.platform.player.sessions.last.position = const Duration(minutes: 5);
      await ctx.settle(_calm);

      expect(find.byType(BackArrow), findsOneWidget);
      expect(shine(tester), 1);
      final line = find.semantics.byLabel('Place in the video');
      expect(line.evaluate().single.value, startsWith('5:00'));
      tester.semantics.increase(line);
      await ctx.settle(const Duration(seconds: 1));
      expect(ctx.platform.player.sessions.last.log.last, startsWith('seek'));
      handle.dispose();
      await ctx.finish();
    });
  });

  group('when the phone is turned', () {
    Future<void> turn(TestContext ctx, Size size) async {
      ctx.tester.view.physicalSize = size;
      await ctx.settle();
    }

    testWidgets('the controls go over the picture and back below it, while the video plays on', (tester) async {
      final ctx = await watch(tester);
      final surface = tester.element(video);

      await turn(ctx, _lying);
      expect(tester.getRect(video), Offset.zero & _lying);
      expect(find.byType(RowList), findsNothing);
      expect(ctx.platform.screenCare!.hasBars, isFalse);
      await turn(ctx, _upright);

      expect(tester.getRect(video), const Rect.fromLTWH(0, 0, 390, 219.375));
      expect(find.byType(RowList), findsOneWidget);
      expect(ctx.platform.screenCare!.hasBars, isTrue);
      expect(tester.element(video), surface);
      expect(ctx.platform.player.sessions, hasLength(1));
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('the keys of a keyboard go on', (tester) async {
      final ctx = await watch(tester);
      await ctx.press([down, down]);

      await ctx.settle(_calm);
      await turn(ctx, _lying);
      expect(find.byType(BackArrow), findsNothing);
      await ctx.press([down]);

      expect(find.byType(BackArrow), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('full screen turns it, and leaving the video gives it back', (tester) async {
      final ctx = await watch(tester);
      final care = ctx.platform.screenCare!;

      await tap(ctx, button(AppIcons.fullScreen));
      expect(care.turned, ScreenTurn.lying);
      await turn(ctx, _lying);
      await tap(ctx, button(AppIcons.turnScreen));
      expect(care.turned, ScreenTurn.upright);
      await turn(ctx, _lying);
      await tap(ctx, find.byType(BackArrow));
      await ctx.settleMessages();
      await ctx.settle();

      expect(find.byType(PlayerScreen), findsNothing);
      expect((care.turned, care.hasBars), (ScreenTurn.free, true));
      await ctx.finish();
    });

    testWidgets('Back leads from the whole screen to the page around the video, and from there away', (tester) async {
      final ctx = await watch(tester);
      final care = ctx.platform.screenCare!;
      await tap(ctx, button(AppIcons.fullScreen));
      await turn(ctx, _lying);

      await ctx.back();
      expect(care.turned, ScreenTurn.upright);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await turn(ctx, _upright);
      await ctx.back();

      expect(find.byType(PlayerScreen), findsNothing);
      expect(care.turned, ScreenTurn.free);
      await ctx.finish();
    });

    testWidgets('Back leaves a video at once whose phone was turned by hand, also after it was turned by the button', (
      tester,
    ) async {
      final ctx = await watch(tester);
      await tap(ctx, button(AppIcons.fullScreen));
      await turn(ctx, _lying);
      await turn(ctx, _upright);
      await turn(ctx, _lying);

      await ctx.back();

      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('a page over the video has the bars of the system', (tester) async {
      final server = LiveTvServer(tester);
      await server.open(phone: _lying);
      final ctx = server.context;
      await ctx.play(newChannel(1));
      expect(ctx.platform.screenCare!.hasBars, isFalse);

      await tap(ctx, find.text('Guide').last);

      expect(ctx.platform.screenCare!.hasBars, isTrue);
      await ctx.finish();
    });
  });

  group('on a phone that lies', () {
    testWidgets('all controls are on the picture, and go together', (tester) async {
      final ctx = await watch(tester, phone: _lying);
      expect([
        find.text('Queue'),
        find.text('Next episode'),
        find.byType(Timeline),
        video,
      ], everyElement(findsOneWidget));
      expectTargets(tester);

      await ctx.settle(_calm);

      expect([find.byType(HandButton), find.byType(Timeline), find.byType(BackArrow)], everyElement(findsNothing));
      await tap(ctx, video);
      expect(find.byType(Timeline), findsOneWidget);
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('the picture fills the screen when asked, and fits it again', (tester) async {
      final ctx = await watch(tester, phone: _lying);
      PictureShape shape() => ctx.services.preferences.pictureShape.value;

      await tap(ctx, button(AppIcons.fitScreen));
      expect(shape(), PictureShape.zoom);
      await tap(ctx, button(AppIcons.fitScreen));

      expect(shape(), PictureShape.fit);
      await ctx.finish();
    });

    testWidgets('while a finger holds the line there is only the place that it leads to', (tester) async {
      final ctx = await watch(tester, phone: _lying);
      ctx.platform.player.sessions.last.position = const Duration(minutes: 5);
      await ctx.settle();
      final line = tester.getRect(find.byType(TimelineTrack));
      bool isSeen(Finder part) => part.hitTestable().evaluate().isNotEmpty;

      await ctx.fingers.pull(
        Offset(line.left + line.width / 6, line.center.dy),
        Offset(line.center.dx, line.center.dy),
        meanwhile: () async {
          await tester.pump(const Duration(milliseconds: 100));
          expect(isSeen(button(AppIcons.pause)), isFalse);
          expect(isSeen(button(AppIcons.cast)), isFalse);
          expect(find.textContaining('15:00'), findsWidgets);
          expect(tester.widget<TimelineTrack>(find.byType(TimelineTrack)).position, const Duration(minutes: 5));
        },
      );
      await ctx.settle();

      expect(isSeen(button(AppIcons.pause)), isTrue);
      expect(ctx.platform.player.sessions.last.log.last, 'seek 900');
      await ctx.finish();
    });

    testWidgets('a finger that comes back to where it began changes nothing, and feels that', (tester) async {
      final felt = feel(tester);
      final ctx = await watch(tester, phone: _lying);
      ctx.platform.player.sessions.last.position = const Duration(minutes: 15);
      await ctx.settle();
      final line = tester.getRect(find.byType(TimelineTrack));
      final finger = await tester.startGesture(line.center);
      expect(felt, isEmpty);
      for (final by in const [100.0, 200.0, 100.0, 2.0, 1.0]) {
        await finger.moveTo(line.center + Offset(by, 0));
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(felt, ['HapticFeedbackType.selectionClick']);
      await finger.up();
      await ctx.settle();

      expect(ctx.platform.player.sessions.last.log.where((entry) => entry.startsWith('seek')), isEmpty);
      await ctx.finish();
    });
  });

  group('on a low page no button lies on another', () {
    for (final (phone, textScale) in const [
      (Size(844, 390), 1.0),
      (Size(667, 375), 1.0),
      (Size(640, 360), 1.0),
      (Size(568, 320), 1.0),
      (Size(844, 390), 1.3),
      (Size(640, 360), 1.3),
      (Size(844, 390), 2.0),
      (Size(640, 360), 2.0),
    ]) {
      for (final edges in const [EdgeInsets.only(left: 47, bottom: 21), EdgeInsets.only(right: 47, bottom: 21)]) {
        final side = edges.left > 0 ? 'left' : 'right';
        final where = 'on $phone with texts at $textScale and a notch at the $side';

        void expectApart(TestContext ctx) {
          final offer = ctx.tester.getRect(find.byType(WhiteOffer));
          for (final sign in [find.byIcon(AppIcons.pause), skip(isForward: false), skip(isForward: true)]) {
            final step = ctx.tester.getRect(find.ancestor(of: sign, matching: find.byType(HandButton)));
            expect(step.overlaps(offer), isFalse, reason: '$step is on $offer');
            expect(step.top, greaterThan(ctx.tester.getRect(button(AppIcons.lockOpen)).bottom));
          }
          expectTargets(ctx.tester);
        }

        testWidgets('$where, at the end of an episode', (tester) async {
          final ctx = await watch(tester, phone: phone, textScale: textScale, edges: edges);
          ctx.platform.player.sessions.last.position = episodeLength - const Duration(seconds: 20);
          await ctx.settle();
          expect(find.text('Up next in 0:20'), findsOneWidget);

          expectApart(ctx);
          await ctx.finish();
        });

        testWidgets('$where, behind live', (tester) async {
          final server = LiveTvServer(tester);
          final ctx = server.context;
          ctx.platform.relay = FakeRelay();
          await ctx.start(phone: phone, textScale: textScale, edges: edges);
          await ctx.play(newChannel(2));
          ctx.platform.player.sessions.last.position = const Duration(minutes: 1);
          await ctx.settle();
          expect(find.text('Go to live'), findsOneWidget);

          expectApart(ctx);
          await ctx.finish();
        });
      }
    }
  });

  group('on a tablet', () {
    testWidgets('held upright the picture can take the whole page, which such a device does not turn', (tester) async {
      final ctx = await watch(tester, phone: const Size(820, 1180));
      expect(find.byType(RowList), findsOneWidget);

      await tap(ctx, button(AppIcons.fullScreen));
      expect(tester.getRect(video), Offset.zero & const Size(820, 1180));
      expect(ctx.platform.screenCare!.turned, ScreenTurn.free);
      await tap(ctx, button(AppIcons.leaveFullScreen));

      expect(find.byType(RowList), findsOneWidget);
      await tap(ctx, button(AppIcons.fullScreen));
      await ctx.back();
      expect(find.byType(RowList), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('that lies the controls are over the picture', (tester) async {
      final ctx = await watch(tester, phone: const Size(1180, 820));

      expect(tester.getRect(video), Offset.zero & const Size(1180, 820));
      expect(button(AppIcons.pause), findsOneWidget);
      expect(button(AppIcons.turnScreen), findsNothing);
      await ctx.finish();
    });
  });

  group('at a desk', () {
    testWidgets('a narrow window has them below the picture, and keys go from one to the next', (tester) async {
      final ctx = await watch(tester, phone: null, window: const Size(480, 700));
      expect(find.byType(PlayerControls), findsNothing);
      expect(button(AppIcons.volume), findsOneWidget);

      await ctx.press([select, down, down]);
      await ctx.press([select]);

      expect(ctx.session.player.state.value.item?.name, 'Episode 2');
      await ctx.finish();
    });

    testWidgets('a wide window has the bar', (tester) async {
      final ctx = await watch(tester, phone: null, window: const Size(1280, 800));

      expect(find.byType(PlayerControls), findsOneWidget);
      expect(find.byType(HandControls), findsNothing);
      await ctx.finish();
    });
  });

  group('on a channel', () {
    Future<TestContext> watchChannel(WidgetTester tester, {Size phone = _upright, bool canSeek = true}) async {
      final server = LiveTvServer(tester);
      if (canSeek) {
        server.context.platform.relay = FakeRelay();
      }
      await server.context.start(phone: phone);
      await server.context.play(newChannel(2));
      await server.context.settle();
      return server.context;
    }

    String? channel(TestContext ctx) => ctx.session.watch.channel.value?.name;

    testWidgets('it says what is on, and below that what is on the others from the next one on', (tester) async {
      final ctx = await watchChannel(tester);

      expect(find.text('2   Channel 2'), findsOneWidget);
      expect(find.text('Show 2-0'), findsOneWidget);
      expect(find.text('On now'), findsOneWidget);
      expect(find.text('Show 3-0'), findsOneWidget);
      expect(find.textContaining('Channel 3 · '), findsOneWidget);
      expect(tester.getTopLeft(find.text('Show 3-0')).dy, lessThan(tester.getTopLeft(find.text('Show 4-0')).dy));
      expect(tester.widgetList<ButtonTile>(find.byType(ButtonTile)).map((tile) => tile.label), [
        'Channels',
        'Number',
        'Record',
        'Guide',
        'More',
      ]);
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('a tap on another one goes there', (tester) async {
      final ctx = await watchChannel(tester);

      await tap(ctx, find.text('Show 3-0'));
      await ctx.settle(const Duration(seconds: 1));

      expect(channel(ctx), 'Channel 3');
      expect(find.text('Show 3-0'), findsOneWidget, reason: 'it is above the line now, and not among the others');
      await ctx.finish();
    });

    testWidgets('the arrows go to the ones beside it', (tester) async {
      final ctx = await watchChannel(tester);

      await tap(ctx, button(AppIcons.arrowUp));
      await ctx.settle(const Duration(seconds: 1));
      expect(channel(ctx), 'Channel 3');
      await tap(ctx, button(AppIcons.arrowDown));
      await tap(ctx, button(AppIcons.arrowDown));
      await ctx.settle(const Duration(seconds: 1));

      expect(channel(ctx), 'Channel 1');
      await ctx.finish();
    });

    for (final phone in const [_upright, _lying]) {
      testWidgets(
        'behind live on ${phone.width.round()} the white button leads back, for a while and with the controls',
        (tester) async {
          final ctx = await watchChannel(tester, phone: phone);
          final session = ctx.platform.player.sessions.last..position = const Duration(minutes: 2);
          final way = find.widgetWithText(WhiteOffer, 'Go to live');
          await ctx.settle();
          expect(way, findsNothing);

          session.position = const Duration(minutes: 1);
          await ctx.settle();
          expect(way, findsOneWidget);
          expect(find.textContaining('min behind live'), findsOneWidget);
          await ctx.settle(const Duration(seconds: 6));
          expect(find.byType(BackArrow), findsNothing);
          expect(way, findsOneWidget, reason: 'longer than the controls');
          await ctx.settle(const Duration(seconds: 4));
          expect(way, findsNothing);

          await tap(ctx, video);
          expect(way, findsOneWidget);
          expectTargets(tester);
          await tap(ctx, way);
          ctx.platform.player.sessions.last.position = const Duration(minutes: 2);
          await ctx.settle();

          expect(ctx.session.player.playback.isAtLive, isTrue);
          expect(way, findsNothing);
          await ctx.finish();
        },
      );
    }

    testWidgets('a tap on how far behind live it is goes there too', (tester) async {
      final ctx = await watchChannel(tester);
      final session = ctx.platform.player.sessions.last..position = const Duration(minutes: 2);
      await ctx.settle();
      session.position = const Duration(minutes: 1);
      await ctx.settle();

      await tap(ctx, find.textContaining('min behind live'));
      ctx.platform.player.sessions.last.position = const Duration(minutes: 2);
      await ctx.settle();

      expect(ctx.session.player.playback.isAtLive, isTrue);
      expect(find.textContaining('behind live'), findsNothing);
      await ctx.finish();
    });

    testWidgets('the menu says which of its lines is the channel from before', (tester) async {
      final ctx = await watchChannel(tester);
      await tap(ctx, button(AppIcons.arrowUp));
      await ctx.settle(const Duration(seconds: 1));

      await tap(ctx, find.widgetWithText(ButtonTile, 'More'));

      final options = tester.widgetList<OptionRow>(find.byType(OptionRow)).map((row) => row.option);
      expect(options.where((option) => option.label == 'Channel 2').map((option) => option.detail), ['Last channel']);
      await ctx.finish();
    });

    for (final (behind, text) in const [
      (Duration(seconds: 22), '0:22 behind live'),
      (Duration(seconds: 60), '1 min behind live'),
      (Duration(minutes: 90), '1h 30m behind live'),
    ]) {
      test('$behind behind live reads $text', () => expect(describeBehind(behind), text));
    }

    testWidgets('one that fails leaves the others in reach', (tester) async {
      final server = LiveTvServer(tester);
      final ctx = server.context;
      ctx.server.answers['POST /Items/c2/PlaybackInfo'] = 500;
      await ctx.start(phone: _upright);
      await ctx.play(newChannel(2));
      await ctx.settle();
      expect(find.byType(ErrorPanel), findsOneWidget);
      expect(tester.getRect(video).contains(tester.getCenter(find.text('Try again'))), isTrue);

      await tap(ctx, find.text('Show 3-0'));
      await ctx.settle(const Duration(seconds: 1));

      expect(find.byType(ErrorPanel), findsNothing);
      expect(phase(ctx), PlaybackPhase.playing);
      await ctx.finish();
    });

    for (final (phone, textScale) in const [
      (_upright, 1.0),
      (Size(360, 780), 1.3),
      (_upright, 2.0),
      (Size(360, 640), 2.0),
      (Size(320, 640), 1.0),
      (_lying, 1.0),
      (_lying, 2.0),
    ]) {
      testWidgets('one that fails says so clear of everything else, on $phone with texts at $textScale', (
        tester,
      ) async {
        final server = LiveTvServer(tester);
        final ctx = server.context;
        ctx.server.answers['POST /Items/c2/PlaybackInfo'] = 500;
        final isUpright = phone.height > phone.width;
        await ctx.start(
          phone: phone,
          textScale: textScale,
          edges: isUpright ? _edges : const EdgeInsets.only(left: 47, bottom: 21),
        );
        await ctx.play(newChannel(2));
        await ctx.settle();

        final words = tester.getRect(find.text("This channel can't be opened"));
        final ways = [
          for (final way in const ['Try again', 'Play it another way', 'Send a report'])
            tester.getRect(find.text(way).hitTestable()),
        ];
        expect(find.byType(BackArrow), findsOneWidget);
        expect(words.top, greaterThanOrEqualTo(tester.getRect(find.byType(BackArrow)).bottom));
        expect(find.byIcon(AppIcons.cast).hitTestable(), findsNothing);
        if (isUpright) {
          final channel = tester.getRect(find.textContaining('Channel 2').first);
          expect(ways.map((way) => way.bottom), everyElement(lessThan(channel.top)));
        }
        expectTargets(tester);
        await tap(ctx, find.byType(BackArrow));
        await ctx.settleMessages();
        await ctx.settle();
        expect(find.byType(PlayerScreen), findsNothing);
        await ctx.finish();
      });
    }
  });

  group('a recording that still runs', () {
    /// Thirty-five minutes of it are there. The player is at [place].
    Future<(TestContext, FakeRelay)> watchRecording(
      WidgetTester tester, {
      Size phone = _upright,
      Duration place = const Duration(minutes: 5),
    }) async {
      final server = LiveTvServer(tester)..record();
      final relay = server.context.platform.relay = FakeRelay()..pieces = 700;
      await server.context.start(phone: phone);
      await server.context.play(newRecording(server));
      server.context.platform.player.sessions.last.position = place;
      await server.context.settle();
      return (server.context, relay);
    }

    Playback playback(TestContext ctx) => ctx.session.player.playback;

    testWidgets('is pulled from its beginning to live, and the button leads there as well', (tester) async {
      final (ctx, _) = await watchRecording(tester);
      expect(find.text('30 min behind live'), findsOneWidget);

      Future<void> pullTo(double share) async {
        final line = tester.getRect(find.byType(TimelineTrack));
        final track = tester.widget<TimelineTrack>(find.byType(TimelineTrack));
        final from = line.left + line.width * track.span.shareOf(playback(ctx).position.value);
        await ctx.fingers.pull(Offset(from, line.center.dy), Offset(line.left + line.width * share, line.center.dy));
        await ctx.settle();
      }

      await pullTo(1);
      expect(playback(ctx).isAtLive, isTrue);
      expect(find.textContaining('behind live'), findsNothing);
      await pullTo(0);
      expect(playback(ctx).position.value, lessThan(const Duration(seconds: 10)));
      await tap(ctx, find.text('Go to live'));
      await ctx.settle();

      expect(playback(ctx).isAtLive, isTrue);
      await ctx.finish();
    });

    for (final phone in const [_upright, _lying]) {
      testWidgets('that ends while one is behind goes on as a video like any other, on ${phone.width.round()}', (
        tester,
      ) async {
        final (ctx, relay) = await watchRecording(tester, phone: phone);
        final session = ctx.platform.player.sessions.last;
        expect(find.text('Go to live'), findsOneWidget);
        expect(find.textContaining('behind live'), findsOneWidget);

        relay.isComplete = true;
        for (var i = 0; i < 10; i++) {
          session.position += const Duration(seconds: 1);
          await ctx.settle();
        }
        ctx.session.player.noteActivity();
        await tap(ctx, video);

        expect(find.text('Go to live'), findsNothing);
        expect(find.textContaining('behind live'), findsNothing);
        expect(find.byType(Timeline), findsOneWidget);
        expect(ctx.platform.player.sessions, [session], reason: 'nothing was opened anew');
        expect(phase(ctx), PlaybackPhase.playing);
        await ctx.finish();
      });
    }
  });
}
