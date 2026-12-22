import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'growing_session_test.dart' show FakeRelay;
import 'live_tv_context.dart';

/// A group or another device, which only takes note of what it is asked to play.
class _Director implements PlaybackDirector {
  final played = <String?>[];

  @override
  Future<void> play(
    List<BaseItemDto> items, {
    required int start,
    required Duration from,
    required TrackChoice tracks,
    required bool isShuffled,
  }) async => played.add(items.single.id);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<LiveTvContext> watching(HeldTimers timers, {int channel = 1, int channels = 5, PlaylistRelay? relay}) async {
    final ctx = LiveTvContext(channels: channels, relay: relay);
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

    test('shows the next channel at once, also while the list is being loaded again', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        await ctx.watch.step(1);
        ctx.server.answers['GET /LiveTv/Channels'] = Completer<Object?>();
        ctx.guide.channels.value.refresh();

        unawaited(ctx.watch.step(1));
        await pumpEventQueue();

        expect(ctx.watch.channel.value!.id, 'c3');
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

  test('remembers the last channel after someone has left it', () async {
    final ctx = LiveTvContext();
    await ctx.watch.goTo(BaseItemDto(newChannel(3)));

    await ctx.queuePlayer.stop();

    expect((ctx.watch.channel.value, ctx.watch.last?.id), (null, 'c3'));
  });

  group('goTo', () {
    test('leaves the channel alone that is on', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);

        await ctx.watch.goTo(BaseItemDto(newChannel(1)));

        expect(opened(ctx), ['c1']);
        expect(ctx.watch.picks.value, 1);
      });
    });
  });

  group('goToProgramme', () {
    Programme on(String channelId) => Programme(
      id: 'p',
      channelId: channelId,
      channelName: 'Elsewhere',
      name: 'News',
      start: DateTime.utc(2026),
      end: DateTime.utc(2027),
    );

    for (final (name, id, title) in [
      ('with what the guide knows about it', 'c3', 'Channel 3'),
      ('with its name when the guide has never seen it', 'c9', 'Elsewhere'),
    ]) {
      test('tunes in to its channel at once, $name', () async {
        final ctx = LiveTvContext();
        await ctx.guide.channels.value.ensure(0);

        unawaited(ctx.watch.goToProgramme(on(id)));

        expect((ctx.watch.channel.value!.id, ctx.watch.channel.value!.name), (id, title));
      });
    }
  });

  group('with a director', () {
    test('a channel that plays on another device is not on here', () async {
      final ctx = LiveTvContext();
      final director = ctx.queuePlayer.director = _Director();

      await ctx.watch.goTo(BaseItemDto(newChannel(3)));

      expect(director.played, ['c3']);
      expect(ctx.watch.channel.value, isNull);
    });

    test('a channel is on as soon as the group takes it', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = LiveTvContext();
        ctx.queuePlayer.director = _Director();
        await ctx.watch.goTo(BaseItemDto(newChannel(3)));

        ctx.queuePlayer.queue.replace([BaseItemDto(newChannel(3))]);
        await ctx.queuePlayer.openPaused(from: Duration.zero);

        expect(ctx.watch.channel.value?.id, 'c3');
      });
    });

    test('a channel that the group does not take is not on either', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        final director = ctx.queuePlayer.director = _Director();
        await ctx.watch.step(1);
        await timers.elapse(channelRest);
        expect(director.played, ['c2']);
        expect(ctx.watch.channel.value!.id, 'c2');

        await timers.elapse(groupQueueLimit);

        expect(ctx.watch.channel.value!.id, 'c1');
      });
    });

    group('going back to the channel that is on', () {
      Future<List<String?>> goBack({required Future<void> Function(LiveTvContext ctx, HeldTimers timers) after}) async {
        final timers = HeldTimers();
        final director = _Director();
        await timers.run(() async {
          final ctx = await watching(timers);
          ctx.queuePlayer.director = director;
          await ctx.watch.goTo(BaseItemDto(newChannel(2)));
          await after(ctx, timers);

          await ctx.watch.goTo(ctx.queuePlayer.state.value.item!);
        });
        return director.played;
      }

      test('takes back what the group was asked for', () async {
        expect(await goBack(after: (_, _) async {}), ['c2', 'c1']);
      });

      test('asks for nothing once the group has refused the other', () async {
        expect(await goBack(after: (_, timers) => timers.elapse(groupQueueLimit)), ['c2']);
      });

      test('asks for nothing once the group is there', () async {
        final played = await goBack(
          after: (ctx, _) async {
            ctx.queuePlayer.queue.replace([BaseItemDto(newChannel(2))]);
            await ctx.queuePlayer.openPaused(from: Duration.zero);
          },
        );

        expect(played, ['c2']);
      });
    });

    test('someone who goes on meanwhile stays there', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        ctx.queuePlayer.director = _Director();
        await ctx.watch.goTo(BaseItemDto(newChannel(2)));
        await timers.elapse(groupQueueLimit - const Duration(milliseconds: 1));

        await ctx.watch.step(1);
        await timers.elapse(const Duration(milliseconds: 1));

        expect(ctx.watch.channel.value!.id, 'c3');
      });
    });
  });

  test('the sleep timer asks over a channel as well, and gives its tuner back', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = await watching(timers);
      ctx.queuePlayer.sleep.stopIn(const Duration(seconds: 50));
      await play(ctx, const Duration(seconds: 3));
      expect(ctx.queuePlayer.offer.value, const SleepOffer(secondsLeft: 50));

      ctx.now = ctx.now.add(const Duration(seconds: 50));
      await ctx.queuePlayer.tick();
      await pumpEventQueue();

      expect(ctx.watch.channel.value, isNull);
      expect(ctx.bodies('/Sessions/Playing/Stopped').single, containsPair('LiveStreamId', 'tuner1'));
    });
  });

  group('behind', () {
    test('is about the channel on screen, and not about the one before', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        await ctx.queuePlayer.pause();
        ctx.now = ctx.now.add(const Duration(minutes: 40));
        await ctx.queuePlayer.tick();
        expect(ctx.watch.shownAt, ctx.now.subtract(const Duration(minutes: 40)));

        await ctx.watch.step(1);

        expect(ctx.watch.shownAt, ctx.now);
      });
    });

    test('grows while paused, and not with the clock of the broadcast', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        await play(ctx, const Duration(seconds: 3));
        expect((ctx.watch.behind, ctx.watch.isBehind), (Duration.zero, false));

        await ctx.queuePlayer.pause();
        ctx.now = ctx.now.add(const Duration(minutes: 5));
        await ctx.queuePlayer.tick();

        expect((ctx.watch.behind, ctx.watch.isBehind), (const Duration(minutes: 4, seconds: 57), true));
        expect(ctx.watch.shownAt, ctx.now.subtract(ctx.watch.behind));
        expect(ctx.watch.timeOf(const Duration(seconds: 3)), ctx.watch.shownAt);
        expect(ctx.watch.timeOf(const Duration(minutes: 5)), ctx.now);
      });
    });

    test('is over after tuning in again, where that is the only way', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers);
        await ctx.queuePlayer.pause();
        ctx.now = ctx.now.add(const Duration(minutes: 5));
        await ctx.queuePlayer.tick();

        await ctx.watch.catchUp();

        expect(ctx.watch.behind, Duration.zero);
        expect(opened(ctx), ['c1', 'c1']);
      });
    });

    test('is over after a jump to the end, without letting go of the tuner', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await watching(timers, relay: FakeRelay()..seconds = List.filled(100, 3));
        await ctx.queuePlayer.tick();
        await ctx.queuePlayer.pause();
        await ctx.queuePlayer.tick();
        expect(ctx.watch.behind, const Duration(minutes: 5));

        unawaited(ctx.watch.catchUp());
        ctx.now = ctx.now.add(growingSeekRest);
        await timers.elapse(growingSeekRest);

        expect(ctx.watch.isBehind, isFalse);
        expect(ctx.queuePlayer.playback.state.value.phase, PlaybackPhase.playing);
        expect(opened(ctx), ['c1']);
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
