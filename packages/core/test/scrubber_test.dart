import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'queue_player_test.dart' show TestContext, newItem;

void main() {
  late TestContext ctx;
  late HeldTimers timers;
  late Scrubber sut;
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
}
