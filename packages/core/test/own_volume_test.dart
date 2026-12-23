import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'fake_time.dart';
import 'queue_player_test.dart' show TestContext;

void main() {
  late FakeTime time;
  setUp(() => time = FakeTime());

  Future<void> play(TestContext ctx, String id) =>
      ctx.sut.play(BaseItemDto(ctx.server.answers['GET /Items/$id']! as Map<String, Object?>));

  int reportsOf(TestContext ctx) =>
      ctx.server.requests.where((request) => request.uri.path == '/Sessions/Playing/Progress').length;

  test(
    'a level is heard at once, and the server is told where it ends',
    () => time.run(() async {
      final ctx = TestContext();
      await play(ctx, 'e1');
      final before = reportsOf(ctx);

      for (final level in [90, 85, 80]) {
        ctx.sut.setLevel(level);
        await time.pass(const Duration(milliseconds: 50));
      }
      expect(ctx.player.current.log.reversed.take(3), ['volume 0.80', 'volume 0.85', 'volume 0.90']);
      expect(reportsOf(ctx), before);
      expect(ctx.device.volume.value, PlaybackVolume.highest);
      await time.pass(volumeRest);

      expect(reportsOf(ctx), before + 1);
      expect(ctx.device.volume.value, 80);
    }),
  );

  test(
    'a level stays for what plays next, and one that was just chosen too',
    () => time.run(() async {
      final ctx = TestContext();
      await play(ctx, 'e1');
      ctx.sut.setLevel(40);

      await ctx.sut.stop();
      expect(ctx.device.volume.value, 40);
      await play(ctx, 'e2');

      expect(ctx.player.current.log, contains('volume 0.40'));
      await time.pass(volumeRest);
      expect(ctx.device.volume.value, 40);
    }),
  );

  test('the next start begins with it', () {
    final device = DevicePreferences(MemoryStore({'volume': '35'}));
    expect(TestContext(device: device).sut.playback.volume.value.level, 35);
  });

  for (final (kept, level) in [('250', 100), ('-3', 0), ('loud', 100)]) {
    test('a kept level of $kept is $level', () {
      expect(
        TestContext(device: DevicePreferences(MemoryStore({'volume': kept}))).sut.playback.volume.value.level,
        level,
      );
    });
  }

  for (final (asked, level) in [(-20, 0), (130, 100)]) {
    test('goes no further than the end: $asked is $level', () {
      final ctx = TestContext()..sut.setLevel(asked);
      addTearDown(ctx.sut.close);
      expect(ctx.sut.playback.volume.value.level, level);
    });
  }

  test(
    'what a phone sets ends with what plays',
    () => time.run(() async {
      final ctx = TestContext();
      ctx.sut.setLevel(60);
      await play(ctx, 'e1');

      await ctx.sut.playback.setVolume(const PlaybackVolume(level: 20));
      ctx.sut.toggleMute();
      await time.pass(volumeRest);
      expect(
        ctx.sut.playback.volume.value,
        isA<PlaybackVolume>().having((it) => (it.level, it.isMuted), '', (20, true)),
      );
      await ctx.sut.stop();

      expect(ctx.device.volume.value, 60);
      expect(
        ctx.sut.playback.volume.value,
        isA<PlaybackVolume>().having((it) => (it.level, it.isMuted), '', (60, false)),
      );
    }),
  );

  test(
    'the sound comes back as loud as it was, and another level brings it back too',
    () => time.run(() async {
      final ctx = TestContext()..sut.setLevel(60);
      await play(ctx, 'e1');

      ctx.sut.toggleMute();
      await time.settle();
      expect(ctx.player.current.log.last, 'volume 0.00');
      ctx.sut.toggleMute();
      await time.settle();
      expect(ctx.player.current.log.last, 'volume 0.60');
      ctx.sut
        ..toggleMute()
        ..setLevel(65);
      await time.settle();

      expect(ctx.player.current.log.last, 'volume 0.65');
    }),
  );
}
