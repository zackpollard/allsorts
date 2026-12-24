import 'package:client/components/line_mouse.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/player/seek_preview.dart';
import 'package:client/screens/player/timeline.dart';
import 'package:client/screens/player_controls.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'test_mouse.dart';

const _window = Size(1280, 800);
const _picture = Offset(640, 300);

/// A picture for each minute of the film, on a sheet of its own.
const _previews = {
  'Trickplay': {
    'source500': {
      '320': {'Width': 320, 'Height': 180, 'TileWidth': 1, 'TileHeight': 1, 'ThumbnailCount': 100, 'Interval': 60000},
    },
  },
};

void main() {
  final line = find.byType(LineMouse);

  Offset placeAt(WidgetTester tester, double share) {
    final box = tester.getRect(line);
    return Offset(box.left + box.width * share, box.center.dy);
  }

  Iterable<String> jumps(TestContext ctx) =>
      ctx.platform.player.sessions.last.log.where((entry) => entry.startsWith('seek'));

  /// What the line says is at the mouse.
  String? hint(WidgetTester tester) => tester
      .widgetList<Text>(find.descendant(of: find.byType(CustomSingleChildLayout), matching: find.byType(Text)))
      .firstOrNull
      ?.data;

  bool hasHighlight(WidgetTester tester) => tester.widget<TimelineTrack>(find.byType(TimelineTrack)).hasFocus;

  /// The film takes 100 minutes, so each hundredth of the line is a minute.
  Future<(TestContext, TestMouse)> play(WidgetTester tester, [Map<String, Object?> extra = const {}]) async {
    final ticks = const Duration(minutes: 100).inTicks;
    final sources = [
      {...(newFilm(500)['MediaSources']! as List<Object?>).first! as Map<String, Object?>, 'RunTimeTicks': ticks},
    ];
    final film = {...newFilm(500), 'RunTimeTicks': ticks, 'MediaSources': sources, ...extra};
    final ctx = TestContext(tester, {
      'POST /Items/m500/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': sources},
    });
    await ctx.start(window: _window);
    await ctx.play(film);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(_picture);
    return (ctx, mouse);
  }

  testWidgets('pointing says what is there, and nothing else happens', (tester) async {
    final (ctx, mouse) = await play(tester);
    await ctx.press([down]);
    expect(hasHighlight(tester), isFalse);

    await mouse.moveTo(placeAt(tester, 0.25));
    expect(hint(tester), '25:00');
    await mouse.moveTo(placeAt(tester, 0.6));
    expect(hint(tester), '1:00:00');
    expect(mouse.cursor, SystemMouseCursors.click);
    await mouse.moveTo(placeAt(tester, 0.05));
    expect(tester.getCenter(find.text('5:00')).dx, moreOrLessEquals(mouse.place.dx, epsilon: 1));

    expect(hasHighlight(tester), isFalse);
    expect(jumps(ctx), isEmpty);
    expect(find.text('Film 500'), findsOneWidget, reason: 'the title stays');
    await mouse.moveTo(_picture);
    expect(hint(tester), isNull);
    await ctx.finish();
  });

  testWidgets('a click goes there once, and the arrows go on from there', (tester) async {
    final (ctx, mouse) = await play(tester);

    await mouse.moveTo(placeAt(tester, 0.5));
    await mouse.press();
    expect(jumps(ctx), ['seek 3000']);

    await ctx.press([right]);
    await ctx.settle();
    expect(jumps(ctx), ['seek 3000', 'seek 3030']);
    await ctx.finish();
  });

  testWidgets('a drag shows the way, also past the ends, and jumps once at the end', (tester) async {
    final (ctx, mouse) = await play(tester);
    final position = ctx.session.player.playback.position;

    final hand = await mouse.hold(placeAt(tester, 0.2));
    expect(find.text('20:00'), findsNWidgets(2), reason: 'above the line and before it');
    await hand.moveTo(placeAt(tester, 0.4) + const Offset(0, -200));
    expect(hint(tester), '40:00');
    await ctx.settle(controlsTimeout * 2);
    expect(find.byType(PlayerControls), findsOneWidget);
    await hand.moveTo(Offset.zero);
    expect(hint(tester), '0:00');
    await hand.moveTo(placeAt(tester, 0.4) + const Offset(0, -200));
    expect(jumps(ctx), isEmpty);
    expect(position.value.inMinutes, 0);
    await hand.release();

    expect(jumps(ctx), ['seek 2400']);
    expect(hint(tester), isNull);
    await ctx.finish();
  });

  testWidgets('Escape during a drag leaves the video where it is, and the screen full', (tester) async {
    final (ctx, mouse) = await play(tester);
    await ctx.press([down]);
    ctx.platform.fullScreen!.isOn.value = true;
    await mouse.moveTo(_picture);

    final hand = await mouse.hold(placeAt(tester, 0.2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await hand.moveTo(placeAt(tester, 0.7));
    expect(ctx.session.player.playback.position.value, lessThan(const Duration(minutes: 1)));
    await hand.release();
    expect(jumps(ctx), isEmpty);
    expect(hasHighlight(tester), isFalse);
    expect(ctx.platform.fullScreen!.isOn.value, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(ctx.platform.fullScreen!.isOn.value, isFalse, reason: 'it is for the screen again');
    expect(find.byType(PlayerScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('what was taken hold of in one video is no place in the next', (tester) async {
    final (ctx, mouse) = await play(tester);
    final hand = await mouse.hold(placeAt(tester, 0.2));

    await ctx.play(newFilm(2));
    await hand.moveTo(placeAt(tester, 0.7));
    await hand.release();

    expect(jumps(ctx), isEmpty);
    expect(ctx.session.player.playback.position.value, lessThan(const Duration(minutes: 1)));
    await ctx.finish();
  });

  testWidgets('a click finds a chapter and a part that can be skipped', (tester) async {
    final (ctx, mouse) = await play(tester, {
      'Chapters': [
        for (final (minute, name) in const [(0, 'Opening Credits'), (3, 'The harbour'), (50, 'The storm')])
          {'Name': name, 'StartPositionTicks': Duration(minutes: minute).inTicks},
      ],
    });

    await mouse.moveTo(placeAt(tester, 0.02));
    expect(hint(tester), '2:00   Intro');
    await mouse.moveTo(placeAt(tester, 0.03) + const Offset(3, 0));
    expect(hint(tester), '3:00   The harbour');
    await mouse.moveTo(placeAt(tester, 0.5) - const Offset(3, 0));
    expect(hint(tester), '50:00   The storm');
    await mouse.press();

    expect(jumps(ctx), ['seek 3000']);
    await ctx.finish();
  });

  testWidgets('a click while a jump still loads goes to where it was pressed', (tester) async {
    final (ctx, mouse) = await play(tester);
    await mouse.moveTo(placeAt(tester, 0.5));
    await mouse.press();
    ctx.session.player.playback.isSeeking.value = true;

    await mouse.moveTo(placeAt(tester, 0.7));
    await mouse.press();
    expect(ctx.session.player.playback.position.value, const Duration(minutes: 70));

    ctx.session.player.playback.isSeeking.value = false;
    await ctx.finish();
  });

  for (final (name, window) in [('at a desk', _window), ('on a TV', null)]) {
    testWidgets('$name nothing leads away from a place in a video without a known length', (tester) async {
      final sources = [
        {...(newFilm(500)['MediaSources']! as List<Object?>).first! as Map<String, Object?>, 'RunTimeTicks': null},
      ];
      final film = newFilm(500, extra: {'RunTimeTicks': null, 'MediaSources': sources});
      final ctx = TestContext(tester, {
        'POST /Items/m500/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': sources},
      });
      await ctx.start(window: window);
      await ctx.play(film, from: const Duration(minutes: 40));
      final before = [...jumps(ctx)];

      await tester.tapAt(tester.getCenter(find.byType(TimelineTrack)));
      await ctx.settle();

      expect(ctx.session.player.canSeek, isTrue);
      expect(jumps(ctx), before);
      expect(line, findsNothing);
      await ctx.finish();
    });
  }

  testWidgets('a key takes the words away together with the pointer', (tester) async {
    final (ctx, mouse) = await play(tester);
    await mouse.moveTo(placeAt(tester, 0.5));

    await ctx.press([LogicalKeyboardKey.tab]);
    expect(mouse.isShown, isFalse);
    expect(hint(tester), isNull);
    await ctx.settle(controlsTimeout);
    await ctx.press([LogicalKeyboardKey.tab]);

    expect(find.byType(PlayerControls), findsOneWidget);
    expect(hint(tester), isNull, reason: 'the line came under a pointer that nobody sees');
    await ctx.finish();
  });

  testWidgets('going along the line builds only what stands above it, and asks for the picture where it stops', (
    tester,
  ) async {
    final pictures = TestContext(tester, const {}).servePictures();
    final (ctx, mouse) = await play(tester, _previews);
    await mouse.moveTo(placeAt(tester, 0.1));
    expect(find.byType(SeekPreviewImage), findsOneWidget);
    await ctx.settlePictures();
    pictures.requests.clear();

    final pointer = TestPointer(1, PointerDeviceKind.mouse, 1)..hover(placeAt(tester, 0.1));
    final built = await countBuilt<Widget>(() async {
      for (var i = 0; i < 40; i++) {
        await tester.sendEventToBinding(pointer.hover(placeAt(tester, 0.2 + 0.01 * i)));
        await tester.pump(const Duration(milliseconds: 5));
      }
    }, where: (element) => element.widget is Timeline || element.widget is PlayerControls || element.widget is Row);
    await tester.pump(previewDelay);

    expect(built, 0);
    expect(hint(tester), '59:00');
    expect([for (final request in pictures.requests) request.pathSegments.last], ['59.jpg']);
    await ctx.finish();
  });

  testWidgets('a place that the mouse comes back to has its own picture again', (tester) async {
    TestContext(tester, const {}).servePictures();
    final (ctx, mouse) = await play(tester, _previews);
    CustomPainter? drawn() => tester
        .widget<CustomPaint>(find.descendant(of: find.byType(SeekPreviewImage), matching: find.byType(CustomPaint)))
        .painter;

    for (final share in [0.1, 0.6]) {
      await mouse.moveTo(placeAt(tester, share));
      await ctx.settlePictures();
    }
    final other = drawn()!;
    await mouse.moveTo(placeAt(tester, 0.1));

    expect(drawn()!.shouldRepaint(other), isTrue);
    await ctx.finish();
  });

  group('on a channel', () {
    /// Ten minutes of the hour are over, and the last two of them can be watched.
    Future<(TestContext, TestMouse)> watch(
      WidgetTester tester, {
      Map<String, Map<String, Object?>> Function(DateTime now)? change,
    }) async {
      final server = LiveTvServer(tester);
      server.changed.addAll(change?.call(server.start) ?? const {});
      server.context.platform.relay = FakeRelay();
      final ctx = await server.open(window: _window);
      await ctx.press([enterKey]);
      await ctx.settle(const Duration(seconds: 2));
      final mouse = TestMouse(ctx);
      await mouse.moveTo(_picture);
      return (ctx, mouse);
    }

    testWidgets('only what there is can be reached, with live after it', (tester) async {
      final (ctx, mouse) = await watch(tester);
      final track = tester.widget<TimelineTrack>(find.byType(TimelineTrack));

      await mouse.moveTo(placeAt(tester, 0.01));
      final earliest = hint(tester);
      await mouse.moveTo(placeAt(tester, track.span.shareOf(Duration.zero)));
      expect(hint(tester), earliest);
      for (final share in [10 / 60, 0.5, 0.99]) {
        await mouse.moveTo(placeAt(tester, share));
        expect(hint(tester), 'Live');
      }
      await ctx.finish();
    });

    testWidgets('the line stays that of the programme it was taken hold of in', (tester) async {
      final (ctx, mouse) = await watch(
        tester,
        change: (now) {
          final change = now.subtract(const Duration(minutes: 1)).toUtc().toIso8601String();
          return {
            '1-0': {'EndDate': change},
            '1-1': {'StartDate': change},
          };
        },
      );
      Duration length() => tester.widget<TimelineTrack>(find.byType(TimelineTrack)).span.length;
      await ctx.press([for (var i = 0; i < 8; i++) left]);
      await ctx.settle();
      await mouse.moveTo(_picture);
      expect(find.text('Show 1-0'), findsOneWidget);

      final hand = await mouse.hold(placeAt(tester, 0.97));
      final before = hint(tester);
      expect(before, isNot('Live'));
      await hand.moveTo(placeAt(tester, 1));
      expect(hint(tester), isNot('Live'));
      await hand.moveTo(placeAt(tester, 0.97));
      expect(hint(tester), before);
      expect(length(), const Duration(minutes: 9));
      await hand.release();
      expect(ctx.session.player.playback.isAtLive, isFalse);
      expect(find.text('Show 1-0'), findsOneWidget);

      await mouse.click(find.text('Live'));
      expect(find.text('Show 1-1'), findsOneWidget);
      expect(length(), const Duration(minutes: 111));
      await ctx.finish();
    });

    testWidgets('a time with am or pm takes one line', (tester) async {
      final (ctx, _) = await watch(tester);
      ctx.session.preferences.reading.clock.value = ClockFormat.hours12;
      await loadStrings(ctx.session.preferences.reading);
      addTearDown(loadStrings);
      await ctx.settle();
      final start = find.descendant(of: find.byType(Timeline), matching: find.textContaining(' pm'));
      expect(tester.getSize(start).height, tester.getSize(find.text('Live')).height);
      await ctx.finish();
    });

    testWidgets('a click on Live goes there', (tester) async {
      final (ctx, mouse) = await watch(tester);
      final playback = ctx.session.player.playback;
      await mouse.moveTo(placeAt(tester, 0.01));
      await mouse.press();
      expect(playback.isAtLive, isFalse);

      await mouse.click(find.text('Live'));
      expect(playback.isAtLive, isTrue);

      await mouse.moveTo(placeAt(tester, 0.01));
      await mouse.press();
      expect(playback.isAtLive, isFalse);
      await mouse.moveTo(placeAt(tester, 0.8));
      await mouse.press();
      expect(playback.isAtLive, isTrue);
      await ctx.finish();
    });
  });

  testWidgets('on a TV only a press does something, and nothing else is there', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.play({
      ...newFilm(1),
      'Chapters': [
        {'Name': 'Opening Credits', 'StartPositionTicks': 0},
        {'Name': 'The harbour', 'StartPositionTicks': const Duration(minutes: 3).inTicks},
      ],
    });
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.addPointer(location: Offset.zero));
    await tester.sendEventToBinding(pointer.hover(placeAt(tester, 0.5)));
    await tester.pump();
    expect(hint(tester), isNull);
    expect(tester.widget<TimelineTrack>(find.byType(TimelineTrack)).parts, isEmpty);

    await tester.sendEventToBinding(pointer.down(placeAt(tester, 0.5)));
    await tester.sendEventToBinding(pointer.up());
    await ctx.settle();

    expect(jumps(ctx), hasLength(1));
    await ctx.finish();
  });
}
