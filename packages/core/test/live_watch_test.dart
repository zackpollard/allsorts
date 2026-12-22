import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'live_tv_context.dart';

void main() {
  Future<LiveTvContext> watching(HeldTimers timers, {int channel = 1, int channels = 5}) async {
    final ctx = LiveTvContext(channels: channels);
    ctx.watch;
    await ctx.queuePlayer.play(BaseItemDto(newChannel(channel)));
    return ctx;
  }

  Future<void> play(LiveTvContext ctx, Duration position) {
    ctx.player.current.position = position;
    return ctx.queuePlayer.tick();
  }

  List<String> opened(LiveTvContext ctx) => [
    for (final request in ctx.server.requests)
      if (request.uri.path.endsWith('/PlaybackInfo')) request.uri.pathSegments[1],
  ];

  group('step', () {
    test('tunes in once after several presses', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);

        await Future.wait([ctx.watch.step(1), ctx.watch.step(1)]);
        await ctx.watch.step(1);
        expect(ctx.watch.channel.value!.id, 'c4');
        expect(opened(ctx), ['c1']);
        await timers.elapse(channelRest);

        expect(opened(ctx), ['c1', 'c4']);
        expect(ctx.watch.previous!.id, 'c1');
      });
    });

    test('goes around both ends', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers, channel: 0);

        await ctx.watch.step(-1);
        expect(ctx.watch.channel.value!.id, 'c4');
        await ctx.watch.step(1);

        expect(ctx.watch.channel.value!.id, 'c0');
        await timers.elapse(channelRest);
        expect(opened(ctx), ['c0']);
      });
    });

    test('reaches channels that were not loaded', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers, channel: 0, channels: channelPageSize * 3);

        await ctx.watch.step(-1);

        expect(ctx.watch.channel.value!.id, 'c${channelPageSize * 3 - 1}');
      });
    });

    test('starts at the first channel when this one left the list', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers, channel: 4);
        ctx.server.answers['GET /LiveTv/Channels'] = {
          'Items': [newChannel(0), newChannel(1)],
          'TotalRecordCount': 2,
        };

        await ctx.watch.step(1);

        expect(ctx.watch.channel.value!.id, 'c0');
      });
    });

    test('is dropped when the person leaves', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);

        await ctx.watch.step(1);
        await ctx.queuePlayer.stop();
        await timers.elapse(channelRest);

        expect(ctx.watch.channel.value, isNull);
        expect(opened(ctx), ['c1']);
      });
    });
  });

  group('goBack', () {
    test('goes to and fro between two channels', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        await ctx.watch.goTo(BaseItemDto(newChannel(3)));

        await ctx.watch.goBack();
        expect(ctx.watch.channel.value!.id, 'c1');
        await ctx.watch.goBack();

        expect(opened(ctx), ['c1', 'c3', 'c1', 'c3']);
      });
    });

    test('does nothing on the first channel', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);

        await ctx.watch.goBack();

        expect(opened(ctx), ['c1']);
      });
    });
  });

  group('goTo', () {
    test('leaves the channel alone that is on', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);

        await ctx.watch.goTo(BaseItemDto(newChannel(1)));

        expect(opened(ctx), ['c1']);
      });
    });
  });

  group('behind', () {
    test('grows while paused, and not with the clock of the broadcast', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        await play(ctx, const Duration(hours: 9));
        expect(ctx.watch.behind, Duration.zero);

        await ctx.queuePlayer.playback.pause();
        ctx.now = ctx.now.add(const Duration(minutes: 5));
        await pumpEventQueue();

        expect(ctx.watch.behind, const Duration(minutes: 5));
        expect(ctx.watch.shownAt, ctx.now.subtract(const Duration(minutes: 5)));
      });
    });

    test('is over after tuning in again', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        await play(ctx, const Duration(seconds: 3));
        ctx.now = ctx.now.add(const Duration(minutes: 5));

        await ctx.watch.catchUp();

        expect(ctx.watch.behind, Duration.zero);
        expect(opened(ctx), ['c1', 'c1']);
      });
    });
  });

  test('gives the tuner back after a long pause', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = await watching(timers);
      await ctx.queuePlayer.playback.pause();
      await timers.elapse(livePauseLimit - const Duration(seconds: 1));
      expect(ctx.bodies('/Sessions/Playing/Stopped'), isEmpty);

      await timers.elapse(const Duration(seconds: 1));

      expect(ctx.bodies('/Sessions/Playing/Stopped'), hasLength(1));
      expect(ctx.watch.channel.value!.id, 'c1');
    });
  });
}
