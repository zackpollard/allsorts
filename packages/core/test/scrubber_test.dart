import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'growing_session_test.dart' show FakeRelay;
import 'live_tv_context.dart' show LiveTvContext, newChannel;
import 'queue_player_test.dart' show TestContext, newItem;

void main() {
  late TestContext ctx;
  late HeldTimers timers;
  late Scrubber sut;
  late LiveTvContext live;
  late Playback playback;
  setUp(() async {
    ctx = TestContext();
    timers = HeldTimers();
    sut = Scrubber(player: ctx.sut, profile: ctx.profile);
    await ctx.sut.play(BaseItemDto(newItem('e1')), from: const Duration(minutes: 10));
    await pumpEventQueue();
    ctx.player.current.log.clear();
  });

  int? seconds() => sut.target.value?.inSeconds;

  test('moves the mark first, and the video once the hand rests', () async {
    timers.run(() {
      sut
        ..move(1)
        ..move(1)
        ..move(-1);
    });
    await pumpEventQueue();
    expect(seconds(), 650);
    expect(ctx.player.current.log, isEmpty);

    timers.fire();
    await pumpEventQueue();

    expect(ctx.player.current.log, ['seek 650']);
    expect(sut.target.value, isNull);
  });

  for (final (name, delivery, rest) in [
    ('a file soon, because it is there in a moment', null, fileScrubDelay),
    ('what the server converts later, because it starts anew for every jump', Delivery.converted, scrubDelay),
  ]) {
    test('moves $name', () async {
      if (delivery != null) {
        ctx.server.answers['POST /Items/e1/PlaybackInfo'] = {
          'PlaySessionId': 'e1',
          'MediaSources': [
            {
              ...(newItem('e1')['MediaSources']! as List).first as Map<String, Object?>,
              'TranscodingUrl': '/videos/e1/master.m3u8',
            },
          ],
        };
        await ctx.sut.playback.selectDelivery(delivery);
        await pumpEventQueue();
      }
      ctx.player.current.log.clear();
      timers.run(() => sut.move(1));

      await timers.elapse(rest - const Duration(milliseconds: 1));
      expect(ctx.player.current.log, isEmpty);
      await timers.elapse(const Duration(milliseconds: 1));

      expect(ctx.player.current.log, [startsWith('seek')]);
    });
  }

  group('with chapters', () {
    // The video is at 10:00, in the second chapter.
    setUp(
      () => ctx.sut.chapters.value = [
        for (final minute in [0, 5, 12, 20])
          Chapter(
            name: '$minute',
            start: Duration(minutes: minute),
          ),
      ],
    );

    for (final (what, directions, place) in [
      ('to the next one', [1], 12),
      ('past several with quick presses', [1, 1], 20),
      ('no further than to the last one', [1, 1, 1], 20),
      ('back to the start of this one', [-1], 5),
      ('from there to the one before', [-1, -1], 0),
      ('no further back than the start', [-1, -1, -1], 0),
      ('there and back', [1, -1], 5),
    ]) {
      test('goes $what, in one jump', () async {
        timers.run(() => directions.forEach(sut.moveToChapter));
        timers.fire();
        await pumpEventQueue();

        expect(ctx.player.current.log, ['seek ${place * 60}']);
      });
    }

    test('goes to the one before when this one has only just begun', () {
      ctx.sut.playback.position.value = const Duration(minutes: 5, seconds: 3);

      timers.run(() => sut.moveToChapter(-1));

      expect(seconds(), 0);
    });
  });

  test('has nowhere to go without chapters', () {
    timers.run(() => sut.moveToChapter(1));

    expect(seconds(), isNull);
  });

  test('goes at once when told to, and only once', () async {
    timers.run(() => sut.move(1));
    sut.confirm();
    timers.fire();
    await pumpEventQueue();

    expect(ctx.player.current.log, ['seek 630']);
  });

  test('stays where it was when called off', () async {
    timers.run(() => sut.move(1));
    sut.cancel();
    timers.fire();
    await pumpEventQueue();

    expect(ctx.player.current.log, isEmpty);
    expect(ctx.sut.playback.position.value, const Duration(minutes: 10));
  });

  test('speeds up while the key is held, up to a sixtieth of the video', () {
    timers.run(() {
      sut.move(-1);
      final places = [seconds()!];
      for (var i = 0; i < 16; i++) {
        sut.move(-1, isRepeat: true);
        places.add(seconds()!);
      }
      final steps = [for (var i = 1; i < places.length; i++) places[i - 1] - places[i]];
      expect(steps, [10, 10, 10, 10, 10, for (var i = 0; i < 11; i++) 20]);
    });
    expect(timers.delays, [heldScrubDelay]);
  });

  test('stays inside the video, short of its very end', () {
    timers.run(() {
      for (var i = 0; i < 200; i++) {
        sut.move(1, isRepeat: i > 0);
      }
      expect(seconds(), 20 * 60 - scrubMargin.inSeconds);
      for (var i = 0; i < 200; i++) {
        sut.move(-1, isRepeat: i > 0);
      }
      expect(seconds(), 0);
    });
  });

  test('takes the lengths this person chose', () {
    ctx.profile.skipForwardSetting.value = '5000';
    timers.run(() => sut.move(1));

    expect(seconds(), 605);
  });

  test('does not take a place in one episode for a place in the next', () async {
    timers.run(() => sut.move(1));
    await ctx.sut.next();
    await pumpEventQueue();
    timers.fire();
    await pumpEventQueue();

    expect(ctx.playing, 'e2');
    expect(ctx.player.current.log, isNot(contains(startsWith('seek'))));
  });

  group('in a video that is still coming in', () {
    /// Five minutes have come in, and someone is [behind] what is broadcast now.
    Future<void> tuneIn({required Duration behind, PlaylistRelay? relay}) async {
      live = LiveTvContext(relay: relay);
      sut = Scrubber(player: live.queuePlayer, profile: live.profile);
      await live.queuePlayer.play(BaseItemDto(newChannel(1)));
      await live.queuePlayer.tick();
      // The list is read beside that.
      await pumpEventQueue();
      live.player.current.position = const Duration(minutes: 5) - behind;
      await live.queuePlayer.tick();
      live.player.current.log.clear();
      playback = live.queuePlayer.playback;
    }

    FakeRelay newRelay() => FakeRelay()..seconds = List.filled(100, 3);

    test('stops as close to what is broadcast now as a jump gets, and says so', () async {
      await timers.run(() async {
        await tuneIn(behind: const Duration(minutes: 1), relay: newRelay());

        sut.move(1);
        expect((seconds(), sut.isAtLive), (4 * 60 + 30, false));
        sut
          ..move(1)
          ..move(1);

        expect((seconds(), sut.isAtLive), (4 * 60 + 51, true));
        sut.move(-1);
        expect((seconds(), sut.isAtLive), (4 * 60 + 41, false));
      });
    });

    test('goes to what is broadcast by the time the hand rests', () async {
      await timers.run(() async {
        await tuneIn(behind: const Duration(minutes: 1), relay: newRelay());
        sut
          ..move(1)
          ..move(1);
        live.now = live.now.add(const Duration(seconds: 9));

        sut.confirm();

        expect(playback.position.value, const Duration(minutes: 5));
      });
    });

    test('leaves the picture alone when that is what it shows already', () async {
      await timers.run(() async {
        await tuneIn(behind: const Duration(seconds: 12), relay: newRelay());

        sut.move(1);
        expect(sut.isAtLive, isTrue);
        sut.confirm();

        expect(playback.position.value, const Duration(minutes: 4, seconds: 48));
      });
    });

    test('goes nowhere on a device that cannot follow', () async {
      await timers.run(() async {
        await tuneIn(behind: const Duration(minutes: 1));

        sut.move(-1);

        expect(sut.target.value, isNull);
      });
    });
  });
}
