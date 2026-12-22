import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show FakePlayer, testCapabilities;

const _length = Duration(minutes: 20);

Map<String, Object?> _item(String id, {String type = 'Episode'}) => {
  'Id': id,
  'Type': type,
  'SeriesId': 's1',
  'RunTimeTicks': _length.inTicks,
  'MediaSources': [
    {
      'Id': id,
      'Container': 'mkv',
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': <Object>[],
    },
  ],
};

class TestContext {
  TestContext({String type = 'Episode'}) {
    for (final id in ['e1', 'e2', 'e3']) {
      server.answers['GET /Items/$id'] = _item(id, type: type);
      server.answers['POST /Items/$id/PlaybackInfo'] = {'PlaySessionId': id, 'MediaSources': _item(id)['MediaSources']};
    }
    final client = server.client();
    final queue = PlayQueue();
    sut = QueuePlayer(
      queue: queue,
      library: Library(client: client, logger: logger),
      device: DevicePreferences(MemoryStore()),
      person: person,
      logger: logger,
      now: () => now,
      playback: Playback(
        client: client,
        player: player,
        planner: PlaybackPlanner(client: client, capabilities: testCapabilities),
        reporter: PlaybackReporter(client: client, logger: logger, queue: queue),
        logger: logger,
        now: () => now,
      ),
    );
  }

  final server = FakeServer({
    'GET /Shows/s1/Episodes': {
      'Items': [_item('e1'), _item('e2'), _item('e3')],
    },
    'POST /Sessions/Playing': 204,
    'POST /Sessions/Playing/Progress': 204,
    'POST /Sessions/Playing/Stopped': 204,
  });
  final player = FakePlayer();
  final logger = MemoryLogger();
  final person = PersonPreferences(MemoryStore(), 'p');
  late final QueuePlayer sut;
  var now = DateTime(2026);

  String? get playing => sut.playback.state.value.item?.id;

  QueuePhase get phase => sut.state.value.phase;

  Future<void> finishItem() async {
    player.current.position = _length;
    await sut.tick();
    player.current.emit(const PlayerEnded());
    await pumpEventQueue();
  }

  Future<void> wait(Duration duration) async {
    now = now.add(duration);
    await sut.tick();
    await pumpEventQueue();
  }
}

void main() {
  group('play', () {
    test('starts an episode without waiting for the ones after it', () async {
      final ctx = TestContext();
      final hold = Completer<Object?>();
      ctx.server.answers['GET /Shows/s1/Episodes'] = hold;

      unawaited(ctx.sut.play(BaseItemDto(_item('e1'))));
      await pumpEventQueue();
      expect(ctx.playing, 'e1');
      hold.complete({
        'Items': [_item('e1'), _item('e2')],
      });
      await pumpEventQueue();

      expect(ctx.sut.queue.state.value.entries.map((entry) => entry.item.id), ['e1', 'e2']);
    });

    test('does not add later episodes to something else started meanwhile', () async {
      final ctx = TestContext();
      final hold = Completer<Object?>();
      ctx.server.answers['GET /Shows/s1/Episodes'] = hold;
      unawaited(ctx.sut.play(BaseItemDto(_item('e1'))));
      await pumpEventQueue();

      await ctx.sut.playAll([BaseItemDto(_item('e3'))]);
      hold.complete({
        'Items': [_item('e1'), _item('e2')],
      });
      await pumpEventQueue();

      expect(ctx.playing, 'e3');
      expect(ctx.sut.queue.state.value.entries, hasLength(1));
    });

    test('says so when the item cannot be fetched, and tries that one again', () async {
      final ctx = TestContext();
      ctx.server.answers['GET /Items/e1'] = const Sequence([ServerUnreachable(''), 404]);
      await ctx.sut.play(BaseItemDto(_item('e1')), from: const Duration(minutes: 1));
      expect(ctx.phase, QueuePhase.failed);

      ctx.server.answers['GET /Items/e1'] = _item('e1');
      await ctx.sut.retry();

      expect(ctx.phase, QueuePhase.open);
      expect(ctx.player.current.log, contains('seek 60'));
    });
  });

  group('at the end', () {
    test('announces the next episode, then plays it', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(_item('e1')));

      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);
      await ctx.wait(const Duration(seconds: 3));
      expect(ctx.sut.state.value.secondsLeft, 5);
      await ctx.wait(const Duration(seconds: 5));

      expect(ctx.playing, 'e2');
      expect(ctx.phase, QueuePhase.open);
    });

    test('waits to be asked when autoplay is off', () async {
      final ctx = TestContext()..person.isAutoplayOn.value = false;
      await ctx.sut.play(BaseItemDto(_item('e1')));

      await ctx.finishItem();
      await ctx.wait(const Duration(minutes: 5));

      expect(ctx.phase, QueuePhase.upNext);
      expect(ctx.sut.state.value.secondsLeft, isNull);
    });

    test('does not count while the app is hidden', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(_item('e1')));
      await ctx.finishItem();

      await ctx.sut.suspend();
      await ctx.wait(const Duration(minutes: 1));
      ctx.sut.resume();
      await ctx.wait(const Duration(seconds: 1));

      expect(ctx.sut.state.value.secondsLeft, 7);
    });

    test('does not count time in which the TV stopped the app altogether', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(_item('e1')));
      await ctx.finishItem();

      await ctx.sut.suspend();
      ctx.now = ctx.now.add(const Duration(minutes: 1));
      ctx.sut.resume();
      await ctx.wait(const Duration(seconds: 1));

      expect(ctx.sut.state.value.secondsLeft, 7);
    });

    test('is over when the announced episode is taken out of the queue', () async {
      final ctx = TestContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(_item(id)),
      ]);
      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);

      ctx.sut.queue.remove(ctx.sut.queue.state.value.after!.id);
      await pumpEventQueue();

      expect(ctx.sut.isIdle, isTrue);
    });

    test('plays something else that is started while the next one is announced', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(_item('e1')));
      await ctx.finishItem();

      await ctx.sut.playAll([BaseItemDto(_item('e3'))]);

      expect(ctx.playing, 'e3');
      expect(ctx.phase, QueuePhase.open);
    });

    test('runs straight on to anything but an episode', () async {
      final ctx = TestContext(type: 'Audio');
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(_item(id, type: 'Audio')),
      ]);

      await ctx.finishItem();

      expect(ctx.playing, 'e2');
    });

    test('is over after the last one', () async {
      final ctx = TestContext(type: 'Movie');
      await ctx.sut.play(BaseItemDto(_item('e1', type: 'Movie')));

      await ctx.finishItem();

      expect(ctx.sut.isIdle, isTrue);
      expect(ctx.player.sessions.every((session) => session.isClosed), isTrue);
    });
  });

  group('previous', () {
    test('starts over first, and goes back when pressed at the start', () async {
      final ctx = TestContext();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(_item(id)),
      ], start: 1);
      await ctx.sut.playback.seekTo(const Duration(minutes: 1));

      await ctx.sut.previous();
      expect((ctx.playing, ctx.sut.playback.position.value), ('e2', Duration.zero));
      await ctx.sut.previous();

      expect(ctx.playing, 'e1');
    });
  });
}
