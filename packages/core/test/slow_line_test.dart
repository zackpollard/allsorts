import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show TestContext;

const _well = Duration(seconds: 25);
const _moment = Duration(milliseconds: 500);

/// What comes in with every second of a stop, in Mbit/s, while a file of 20 Mbit/s waits for five seconds of video.
const _tooSlow = [16, 16, 16, 16, 16, 16];

void main() {
  group('a line that is a little too slow and stops the picture again and again', () {
    /// The picture stands still while [rates] come in.
    Future<void> wait(TestContext ctx, List<num> rates) async {
      for (final rate in rates) {
        for (var half = 0; half < 2; half++) {
          final received = ctx.player.current.arrival.received ?? 0;
          ctx.player.current.arrival = (received: received + (rate * 1000000 / 8 / 2).ceil(), buffered: null);
          await ctx.advance(_moment, isMoving: false);
        }
      }
    }

    /// Plays well, and stops as often as it may before something is done about it.
    Future<TestContext> stop({
      TestContext? context,
      int times = mostDroughts,
      List<num> rates = _tooSlow,
      Duration between = _well,
      double speed = 1,
    }) async {
      final ctx = context ?? TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.setSpeed(speed);
      await ctx.advance(between);
      for (var time = 0; time < times; time++) {
        await wait(ctx, rates);
        await ctx.advance(_moment);
        await ctx.advance(between);
      }
      expect(ctx.player.sessions, hasLength(1));
      return ctx;
    }

    void expectLowered(TestContext ctx) {
      expect(ctx.notices, [PlaybackNotice.qualityLowered]);
      expect(ctx.player.sessions, hasLength(2));
    }

    void expectLeft(TestContext ctx) {
      expect(ctx.notices, isEmpty);
      expect(ctx.player.sessions, hasLength(1));
    }

    test('lowers the quality the third time, without a long wait', () async {
      final ctx = await stop();

      await wait(ctx, _tooSlow.sublist(1, droughtLimit.inSeconds));
      expectLeft(ctx);
      await wait(ctx, _tooSlow.sublist(0, 1));

      expectLowered(ctx);
    });

    test('is given as many stops again at the lower quality', () async {
      final ctx = await stop();
      await wait(ctx, _tooSlow);
      expectLowered(ctx);
      await ctx.advance(_well);

      await wait(ctx, [2, 2, 2, 2, 2, 2]);

      expectLowered(ctx);
    });

    test('is given as many stops again when someone picks a quality', () async {
      final ctx = await stop();
      await ctx.sut.setMaxBitrate(40000000);
      await ctx.advance(_well);

      await wait(ctx, _tooSlow);

      expect(ctx.notices, isEmpty);
    });

    for (final (name, bitrate, speed) in [
      ('a scene that needs more than the average', 14000000, 1.0),
      ('a film that is played faster', 14000000, 1.5),
      ('a film of which nobody knows what it needs', null, 1.0),
    ]) {
      test('lowers the quality of $name', () async {
        final context = TestContext(bitrate: bitrate);
        final ctx = await stop(context: context, speed: speed);

        await wait(ctx, _tooSlow);

        expectLowered(ctx);
      });
    }

    test('lowers the quality also when it was gone at first', () async {
      const rates = [0, 0, 0, 16, 16, 16, 16, 16];
      final ctx = await stop(rates: rates);

      await wait(ctx, rates);

      expectLowered(ctx);
    });

    test('lowers the quality when the device counts what comes in only once a second', () async {
      final ctx = await stop();

      for (var second = 0; second < 6; second++) {
        final received = ctx.player.current.arrival.received ?? 0;
        ctx.player.current.arrival = (received: received + 2000000, buffered: null);
        for (var look = 0; look < 4; look++) {
          await ctx.advance(_moment ~/ 2, isMoving: false);
        }
      }

      expectLowered(ctx);
    });

    test('is let be when there is no lower quality', () async {
      final ctx = TestContext(bitrate: 14000000);
      await ctx.sut.start(ctx.item, maxBitrate: qualitySteps.last);
      for (var time = 0; time < mostDroughts + 1; time++) {
        await ctx.advance(_well);
        await wait(ctx, _tooSlow);
        await ctx.advance(_moment);
      }

      expectLeft(ctx);
    });

    for (final (name, times, rates, between) in [
      ('it is only the second time', mostDroughts - 1, _tooSlow, _well),
      ('a fast line was gone for a while', mostDroughts, [0, 0, 0, 0, 100], _well),
      ('a fast line was gone for longer', mostDroughts, [0, 0, 0, 0, 0, 0, 0, 0, 100], _well),
      ('it was just gone', mostDroughts, [0, 0, 0, 100], _well),
      ('it was over at once', mostDroughts, [90, 90], _well),
      ('the times before were long ago', mostDroughts, _tooSlow, droughtMemory),
    ]) {
      test('is let be when $name', () async {
        final ctx = await stop(times: times, rates: rates, between: between);

        await wait(ctx, rates);

        expectLeft(ctx);
      });
    }

    test('is let be when nobody knows what comes in', () async {
      final ctx = await stop(times: 0);
      for (var time = 0; time < mostDroughts + 1; time++) {
        await ctx.advance(_moment * 12, isMoving: false);
        await ctx.advance(_well);
      }

      expectLeft(ctx);
    });

    test('is let be when only the first stops were its fault', () async {
      final ctx = await stop();

      await wait(ctx, [0, 0, 0, 0, 0, 0]);

      expectLeft(ctx);
    });

    test('is let be when the picture waits after a jump', () async {
      final ctx = await stop();

      await ctx.sut.seekBy(const Duration(minutes: 1));
      await wait(ctx, _tooSlow);

      expectLeft(ctx);
    });

    test('is not blamed for the waits after jumps', () async {
      final ctx = await stop(times: 0);
      for (var jump = 0; jump < mostDroughts; jump++) {
        await ctx.sut.seekBy(const Duration(minutes: 1));
        await wait(ctx, _tooSlow);
        await ctx.advance(_moment);
        await ctx.advance(_well);
      }

      await wait(ctx, _tooSlow);

      expectLeft(ctx);
    });

    test('lowers the quality of a video that the server makes', () async {
      final ctx = await stop(context: TestContext(isDirect: false));

      await wait(ctx, _tooSlow);

      expectLowered(ctx);
    });

    test('is let be when a server is slow to make the video, which comes in pieces', () async {
      const pieces = [90, 0, 0, 0, 0, 90];
      final ctx = await stop(context: TestContext(isDirect: false), rates: pieces);

      await wait(ctx, pieces);

      expectLeft(ctx);
    });

    test('lowers the quality again of a film that is converted for its colours', () async {
      final context = TestContext(
        bitrate: 60000000,
        video: const {'Codec': 'vp9', 'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'},
        ranges: ShownRanges(MemoryStore(), software: '1'),
      )..player.shown = (range: VideoRangeType.sdr, isConverted: false);
      await context.sut.start(context.item);
      await context.advance(const Duration(seconds: 2));
      await context.advance(const Duration(seconds: 2));
      expect(context.player.current.isConverted, isTrue);
      final before = context.notices.length;

      for (var time = 0; time < (mostDroughts + 1) * 2; time++) {
        await context.advance(_well);
        await wait(context, [5, 5, 5, 5, 5, 5]);
        await context.advance(_moment);
      }

      expect(context.notices.skip(before), everyElement(PlaybackNotice.qualityLowered));
      expect(context.notices.skip(before), hasLength(2));
      expect(context.player.current.isConverted, isTrue);
    });
  });
}
