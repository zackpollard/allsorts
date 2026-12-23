import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'music_playback_test.dart' show MusicContext;
import 'queue_player_test.dart' show TestContext;

class FakeDirector implements PlaybackDirector {
  final log = <String>[];

  @override
  Future<void> play(
    List<BaseItemDto> items, {
    required int start,
    required Duration from,
    required TrackChoice tracks,
    required bool isShuffled,
  }) async => log.add(
    'play ${items.map((item) => item.id).join(',')} at $start from ${from.inSeconds}${isShuffled ? ' shuffled' : ''}',
  );

  @override
  Future<void> unpause() async => log.add('unpause');

  @override
  Future<void> pause() async => log.add('pause');

  @override
  Future<void> seekTo(Duration position) async => log.add('seek ${position.inSeconds}');

  @override
  Future<void> goTo(QueueEntry entry) async => log.add('go to ${entry.item.id}');

  @override
  Future<void> onEnded() async => log.add('ended');

  @override
  Future<void> add(List<BaseItemDto> items, {required bool isNext}) async =>
      log.add('add ${items.map((item) => item.id).join(',')}${isNext ? ' next' : ''}');

  @override
  Future<void> remove(String entryId) async => log.add('remove');

  @override
  Future<void> keepCurrent() async => log.add('keep current');

  @override
  Future<void> move(String entryId, int to) async => log.add('move to $to');

  @override
  Future<void> setRepeat(RepeatMode repeat) async => log.add(repeat.value);

  @override
  Future<void> setOrder(PlaybackOrder order) async => log.add(order.value);
}

void main() {
  BaseItemDto episode(TestContext ctx, String id) =>
      BaseItemDto(ctx.server.answers['GET /Items/$id']! as Map<String, Object?>);

  Future<(TestContext, FakeDirector)> newDirected() async {
    final ctx = TestContext();
    await ctx.sut.playAll([
      for (final id in ['e1', 'e2', 'e3']) episode(ctx, id),
    ], start: 1);
    final director = FakeDirector();
    ctx.sut.director = director;
    return (ctx, director);
  }

  group('with a director', () {
    final wishes = <String, (Future<void> Function(QueuePlayer), String)>{
      'pause': ((player) => player.pause(), 'pause'),
      'unpause': ((player) => player.unpause(), 'unpause'),
      'toggle while playing': ((player) => player.togglePause(), 'pause'),
      'seek': ((player) => player.seekTo(const Duration(seconds: 90)), 'seek 90'),
      'skip ahead': ((player) => player.seekBy(const Duration(seconds: 30)), 'seek 30'),
      'next': ((player) => player.next(), 'go to e3'),
      'previous near the start': ((player) => player.previous(), 'go to e1'),
      'add': ((player) async => player.queue.add([player.state.value.item!]), 'add e2'),
      'add next': ((player) async => player.queue.addNext([player.state.value.item!]), 'add e2 next'),
      'remove': ((player) async => player.queue.remove('entry0'), 'remove'),
      'clear': ((player) async => player.queue.keepCurrent(), 'keep current'),
      'move': ((player) async => player.queue.move('entry0', 2), 'move to 2'),
      'repeat': ((player) async => player.queue.setRepeat(RepeatMode.repeatAll), 'RepeatAll'),
      'shuffle': ((player) async => player.queue.setOrder(PlaybackOrder.shuffle), 'Shuffle'),
    };
    for (final MapEntry(key: name, value: (wish, asked)) in wishes.entries) {
      test('$name is asked for and changes nothing here', () async {
        final (ctx, director) = await newDirected();
        final queue = ctx.sut.queue.state.value;
        final log = [...ctx.player.current.log];

        await wish(ctx.sut);

        expect(director.log, [asked]);
        expect(ctx.sut.queue.state.value, same(queue));
        expect(ctx.player.current.log, log);
      });
    }

    test('the device giving the sound back is left to them', () async {
      final (ctx, director) = await newDirected();

      ctx.player.current
        ..emit(const PlayerInterrupted())
        ..emit(const PlayerReleased());
      await pumpEventQueue();

      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);
      expect(director.log, isEmpty);
    });

    test('an episode is asked for together with the ones after it', () async {
      final (ctx, director) = await newDirected();

      await ctx.sut.play(episode(ctx, 'e1'), from: const Duration(seconds: 5));

      expect(director.log, ['play e1,e2,e3 at 0 from 5']);
      expect(ctx.playing, 'e2');
    });

    test('someone who goes on does so where the others will be', () async {
      final (ctx, _) = await newDirected();
      ctx.person.resumeStepBack.value = 10;

      expect(ctx.sut.getResumePoint(episode(ctx, 'e1'), const Duration(minutes: 5)), const Duration(minutes: 5));
    });

    test('everyone goes at the same speed', () async {
      final ctx = TestContext();
      await ctx.sut.play(episode(ctx, 'e1'));
      await ctx.sut.setSpeed(1.5);

      ctx.sut.director = FakeDirector();
      await ctx.sut.setSpeed(2);

      expect(ctx.sut.canSetSpeed, isFalse);
      expect(ctx.sut.playback.state.value.speed, 1);
    });

    test('an intro is offered to be skipped, whatever this person set', () async {
      final ctx = TestContext();
      const intro = {'Type': 'Intro', 'StartTicks': 0, 'EndTicks': 600000000};
      final item = ctx.server.answers['GET /Items/e1']! as Map<String, Object?>;
      final source = {...(item['MediaSources']! as List).first as Map<String, Object?>, 'HasSegments': true};
      ctx.server.answers.addAll({
        'GET /Items/e1': {
          ...item,
          'MediaSources': [source],
        },
        'GET /MediaSegments/${source['Id']}': {
          'Items': [intro],
        },
      });
      ctx.person.segmentAction(MediaSegmentType.intro).value = SegmentAction.skip;
      final director = FakeDirector();
      ctx.sut.queue.adopt([QueueEntry(id: 'g1', item: episode(ctx, 'e1'))], index: 0);
      ctx.sut.director = director;
      await ctx.sut.openPaused(from: Duration.zero);

      await ctx.wait(Duration.zero);
      expect(ctx.sut.offer.value, isA<SkipOffer>());
      expect(director.log, isEmpty);

      await ctx.sut.acceptOffer();
      expect(director.log, ['seek 60']);
    });

    test('the end is told, and nothing else starts', () async {
      final (ctx, director) = await newDirected();

      await ctx.finishItem();

      expect(director.log, ['ended']);
      expect(ctx.playing, 'e2');
      expect(ctx.phase, QueuePhase.open);
    });
  });

  test('leaves a song that cannot be played here to the director', () async {
    final ctx = MusicContext();
    await ctx.player.playAll(ctx.songs);
    final director = FakeDirector();
    ctx.player.director = director;
    ctx.server.answers['GET /Items/s2'] = 404;

    ctx.player.queue.goTo(ctx.player.queue.state.value.after);
    await ctx.player.openPaused(from: Duration.zero);
    await pumpEventQueue();

    expect((ctx.playing, ctx.player.state.value.phase), ('s2', QueuePhase.failed));
    expect(director.log, isEmpty);
  });

  test('opens an item without starting it', () async {
    final ctx = TestContext();
    ctx.sut.queue.adopt([QueueEntry(id: 'g1', item: episode(ctx, 'e1'))], index: 0);

    await ctx.sut.openPaused(from: const Duration(minutes: 1));

    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);
    expect(ctx.player.current.log, ['prepare', 'seek 60']);
  });

  group('what others see', () {
    Map<String, Object?> lastReport(TestContext ctx) =>
        ctx.server.to('/Sessions/Playing/Progress').last.body! as Map<String, Object?>;

    test('is told at once when the queue plays another way', () async {
      final ctx = TestContext();
      await ctx.sut.play(episode(ctx, 'e1'));

      ctx.sut.queue.setRepeat(RepeatMode.repeatAll);
      await pumpEventQueue();

      expect(lastReport(ctx)['RepeatMode'], 'RepeatAll');
    });

    test('includes the volume, which lasts until playing stops', () async {
      final ctx = TestContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) episode(ctx, id),
      ]);

      await ctx.sut.playback.setVolume(const PlaybackVolume(level: 40));
      await pumpEventQueue();
      expect(ctx.player.current.log, contains('volume 0.40'));
      expect(lastReport(ctx), containsPair('VolumeLevel', 40));
      await ctx.sut.next();
      expect(ctx.player.current.log, contains('volume 0.40'));
      await ctx.sut.stop();

      expect(ctx.sut.playback.volume.value.level, PlaybackVolume.highest);
    });

    test('leaves out how far a song is turned down to match the others', () async {
      final ctx = TestContext();
      await ctx.sut.play(episode(ctx, 'e1'));

      await ctx.sut.playback.setLoudness(0.5);
      await ctx.sut.playback.setVolume(const PlaybackVolume(level: 40));
      await pumpEventQueue();

      expect(ctx.player.current.log.last, 'volume 0.20');
      expect(lastReport(ctx), containsPair('VolumeLevel', 40));
    });

    test('says when the sound is off', () async {
      final ctx = TestContext();
      await ctx.sut.play(episode(ctx, 'e1'));

      await ctx.sut.playback.setVolume(const PlaybackVolume(level: 40, isMuted: true));
      await pumpEventQueue();

      expect(ctx.player.current.log, contains('volume 0.00'));
      expect(lastReport(ctx), allOf(containsPair('IsMuted', true), containsPair('VolumeLevel', 40)));
    });
  });
}
