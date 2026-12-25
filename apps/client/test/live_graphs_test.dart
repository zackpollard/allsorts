import 'package:client/screens/player/live_graphs.dart';
import 'package:client/screens/player/playback_info.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';

/// What the server guesses about a channel until it knows better.
const _guess = {
  'Id': 'live1',
  'Container': 'ts',
  'IsInfiniteStream': true,
  'Bitrate': 30384000,
  'TranscodingUrl': '/videos/live/master.m3u8',
  'MediaStreams': [
    {'Type': 'Video', 'Index': 0, 'Codec': 'hevc', 'BitRate': 30000000},
    {'Type': 'Audio', 'Index': 1, 'Codec': 'ac3', 'BitRate': 384000},
  ],
};

GraphPoint _at(int secondsAgo, double? value) => (age: Duration(seconds: secondsAgo), value: value);

void main() {
  group('findGraphTop', () {
    for (final (highest, before, expected) in [
      (0.0, null, 2.0),
      (0.4, null, 2.0),
      (8.0, null, 10.0),
      (10.0, null, 10.0),
      (24.1, null, 30.0),
      (87.0, null, 100.0),
      (31.0, 30.0, 50.0),
      (29.5, 50.0, 50.0),
      (23.0, 50.0, 30.0),
      (0.0, 50.0, 2.0),
    ]) {
      test('ends at $expected for $highest${before == null ? '' : ' when it ended at $before'}', () {
        expect(findGraphTop(highest, before: before), expected);
      });
    }
  });

  group('traceGraph', () {
    List<List<Offset>> trace(List<GraphPoint> points) => traceGraph(points, top: 10, size: const Size(60, 20));

    test('puts the newest at the right edge, and nothing at the bottom', () {
      final line = trace([_at(2, 10), _at(1, 5), _at(0, 0)]).single;

      expect([for (final Offset(:dx, :dy) in line) (dx.round(), dy.round())], [(58, 0), (59, 10), (60, 20)]);
    });

    test('has a gap wherever nobody knew, and wherever nobody looked', () {
      final lines = trace([_at(20, 1), _at(19, null), _at(18, 1), _at(17, 1), _at(5, 1), _at(3, 1), _at(2, null)]);

      expect(lines.map((line) => line.length), [1, 2, 2]);
    });

    test('is empty without anything known', () => expect(trace([_at(1, null), _at(0, null)]), isEmpty));
  });

  group('the overlay', () {
    Future<void> switchInfo(TestContext ctx) async {
      await ctx.press([down, right, right, right, right, right, right, select]);
      await ctx.choose('Playback information');
    }

    Future<TestContext> open(
      WidgetTester tester, {
      PlaylistRelay? relay,
      BaseItemKind type = BaseItemKind.tvChannel,
      Map<String, Object?> source = _guess,
      Duration position = Duration.zero,
    }) async {
      final ctx = TestContext(tester, {
        'POST /Items/live/PlaybackInfo': {
          'PlaySessionId': 'p',
          'MediaSources': [source],
        },
      });
      ctx.platform.relay = relay;
      await ctx.start();
      await ctx.play({
        'Id': 'live',
        'Name': 'The Evening Show',
        'Type': type.value,
        'MediaType': 'Video',
        'MediaSources': [
          {...source, 'Id': 'live'},
        ],
      });
      await ctx.settle();
      ctx.platform.player.sessions.last.position = position;
      await switchInfo(ctx);
      expect(find.byType(PlaybackInfo), findsOneWidget);
      return ctx;
    }

    /// Lets a second pass on a channel. Null for what the player does not say.
    Future<void> pass(TestContext ctx, {int? bytes, double? buffered, bool isMoving = true}) async {
      final session = ctx.platform.player.sessions.last;
      session
        ..position += isMoving ? liveStatsRefresh : Duration.zero
        ..arrival = Arrival(
          received: bytes == null ? null : (session.arrival.received ?? 0) + bytes,
          buffered: buffered == null ? null : Duration(milliseconds: (buffered * 1000).round()),
        );
      await ctx.settle(liveStatsRefresh);
    }

    Finder textIn(String text) => find.descendant(of: find.byType(LiveGraphs), matching: find.text(text));

    testWidgets('does not guess how the channel was sent once the app was out of sight', (tester) async {
      final ctx = await open(tester, relay: FakeRelay());

      hideApp(tester);
      await ctx.settle();
      showApp(tester);
      await ctx.settle();

      expect(find.byType(PlaybackInfo), findsOneWidget);
      expect(find.text('Converted by your server'), findsNothing);
      await ctx.finish();
    });

    testWidgets('shows how a channel comes in, in numbers and graphs', (tester) async {
      final relay = FakeRelay();
      final ctx = await open(tester, relay: relay, position: const Duration(seconds: 110));

      // Nothing came while the menu was open. It takes a while until that is forgotten.
      for (var second = 1; second <= 45; second++) {
        relay.pieces += second % 3 == 0 ? 1 : 0;
        await pass(ctx, bytes: second % 3 == 0 ? 9037500 : 0, buffered: 8);
      }

      expect(textIn('Coming in'), findsOneWidget);
      expect(textIn('24.1 Mbps'), findsOneWidget);
      expect(textIn('Behind live'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^1\d\.\d s$')), findsOneWidget);
      expect(textIn('Buffer'), findsOneWidget);
      expect(textIn('8.0 s'), findsOneWidget);
      expect(find.byType(LiveGraph), findsNWidgets(3));
      await ctx.finish();
    });

    testWidgets('paints nothing else of the player anew every second', (tester) async {
      final ctx = await open(tester, relay: FakeRelay());
      await pass(ctx, bytes: 9000000, buffered: 9.9);
      // By then the controls are gone.
      for (var second = 0; second < 10; second++) {
        await pass(ctx, bytes: 9000000, buffered: 9.9);
      }

      final painted = <RenderObject>[];
      debugOnProfilePaint = painted.add;
      await pass(ctx, bytes: 9000000, buffered: 10.1);
      debugOnProfilePaint = null;

      bool isIn(Type screen, RenderObject? object) =>
          object != null && (object == tester.renderObject(find.byType(screen)) || isIn(screen, object.parent));
      final ofPlayer = painted.where((object) => isIn(PlayerScreen, object));
      expect(textIn('10.1 s'), findsOneWidget);
      expect(ofPlayer, isNotEmpty);
      expect(ofPlayer.where((object) => !isIn(LiveGraphs, object)), isEmpty);
      await ctx.finish();
    });

    testWidgets('leaves out what this device never says', (tester) async {
      final ctx = await open(tester, relay: FakeRelay());

      await pass(ctx);
      await pass(ctx);

      expect(textIn('Behind live'), findsOneWidget);
      expect(find.byType(LiveGraph), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has a dash for what is unknown for now', (tester) async {
      final ctx = await open(tester, relay: FakeRelay());
      await pass(ctx, buffered: 8);
      expect(textIn('8.0 s'), findsOneWidget);

      await pass(ctx);

      expect(textIn('–'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('shows how a film comes in and what the player has of it, and nothing about live', (tester) async {
      final ctx = await open(
        tester,
        relay: FakeRelay(),
        type: BaseItemKind.movie,
        source: const {
          'Id': 'live',
          'Container': 'mkv',
          'Bitrate': 26000000,
          'SupportsDirectPlay': true,
          'RunTimeTicks': 36000000000,
        },
      );

      for (var second = 0; second < 15; second++) {
        await pass(ctx, bytes: 3012500, buffered: 21.3);
      }

      expect(textIn('Coming in'), findsOneWidget);
      expect(textIn('24.1 Mbps'), findsOneWidget);
      expect(textIn('Buffer'), findsOneWidget);
      expect(textIn('21.3 s'), findsOneWidget);
      expect(textIn('Behind live'), findsNothing);
      expect(find.byType(LiveGraph), findsNWidgets(2));
      expect(find.textContaining('26\u00a0Mbps'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('puts the real bitrate in the place of what the server guesses', (tester) async {
      final ctx = await open(tester, relay: FakeRelay());

      await pass(ctx);
      await pass(ctx);

      expect(find.textContaining('HEVC'), findsOneWidget);
      expect(find.textContaining('24\u00a0Mbps'), findsOneWidget);
      expect(find.textContaining('30'), findsNothing);
      await ctx.finish();
    });

    testWidgets('asks the server for nothing more once it is closed', (tester) async {
      final relay = FakeRelay();
      final ctx = await open(tester, relay: relay, position: const Duration(seconds: 100));
      Future<void> goOn(int seconds) async {
        for (var second = 1; second <= seconds; second++) {
          relay.pieces += second % 3 == 0 ? 1 : 0;
          await pass(ctx, bytes: 1000000, buffered: 5);
        }
      }

      final before = relay.requests;
      await goOn(20);
      expect(relay.requests - before, greaterThan(10));

      // The controls are gone by now. Down would lead to the other channels.
      await ctx.press([select]);
      await switchInfo(ctx);
      expect(find.byType(PlaybackInfo), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);
      final requests = relay.requests;
      await goOn(20);

      // The timeline has the list read every ten seconds.
      expect(relay.requests - requests, lessThanOrEqualTo(4));
      await ctx.finish();
    });

    testWidgets('stays readable while values rise, fall to nothing and are unknown', (tester) async {
      final relay = FakeRelay();
      final ctx = await open(tester, relay: relay, position: const Duration(seconds: 100));

      for (var second = 1; second <= 60; second++) {
        final isUnknown = second > 40 && second < 46;
        final isStuck = second > 24 && second <= 38;
        relay.pieces += second % 3 == 0 && !isStuck ? 1 : 0;
        await pass(
          ctx,
          bytes: isUnknown ? null : (isStuck ? 0 : (second % 3 == 0 ? 3000000 + second * 150000 : 0)),
          buffered: isUnknown
              ? null
              : (isStuck ? (12 - (second - 24)).clamp(0, 12).toDouble() : (second < 24 ? 4 + second / 3 : 9)),
          isMoving: second < 36 || second > 40,
        );
        if (second == 38 || second == 60) {
          await ctx.shoot('live_graphs_$second');
        }
      }

      expect(find.byType(LiveGraph), findsNWidgets(3));
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });
  });

  testWidgets('writes numbers that keep their width, and long waits as a clock', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    expect([0, 940000, 24000000].map(formatIncoming), ['0.0 Mbps', '0.9 Mbps', '24.0 Mbps']);
    expect(const [Duration.zero, Duration(milliseconds: 14240), Duration(seconds: 125)].map(formatWait), [
      '0.0 s',
      '14.2 s',
      '2:05',
    ]);
    await ctx.finish();
  });

  test('the facts speak of no error when the app asked for another way', () {
    final rows = describePlayback(
      const PlaybackState(),
      const TranscodingInfo({
        'TranscodeReasons': ['ContainerNotSupported', 'DirectPlayError'],
      }),
      null,
    );

    expect(rows, contains(('Because', 'Container not supported  ·  This app asked for it')));
  });

  test('the facts say how much is converted, also when the server no longer does', () {
    final rows = describePlayback(const PlaybackState(), const TranscodingInfo({}), null, percentConverted: 99.6);
    final unknown = describePlayback(const PlaybackState(), const TranscodingInfo({}), null);

    expect(rows, contains(('Converted', '100\u00a0%')));
    expect(unknown.map((row) => row.$1), isNot(contains('Converted')));
  });

  testWidgets('leaves the guess about a picture that the server converts, whose bitrate nobody measured', (
    tester,
  ) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    final state = PlaybackState(source: const MediaSourceInfo(_guess), method: PlayMethod.transcode);
    final conversion = TranscodingInfo.of(isVideoDirect: false, videoCodec: 'h264', bitrate: 8000000);

    final rows = describePlayback(state, conversion, null, measuredBitrate: 6000000);

    expect(rows, contains(('Picture', 'HEVC  ·  30\u00a0Mbps')));
    expect(rows, contains(('Sent as', 'H.264  ·  6\u00a0Mbps')));
    await ctx.finish();
  });
}
