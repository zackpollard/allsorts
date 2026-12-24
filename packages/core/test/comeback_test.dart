import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_director_test.dart' show FakeDirector;
import 'queue_player_test.dart' show TestContext, newItem;

const _place = Duration(minutes: 5);

void main() {
  late MemoryStore store;
  setUp(() => store = MemoryStore());

  (TestContext, Comeback) start({String accountId = 'p'}) {
    final ctx = TestContext();
    ctx.server.answers['GET /Items'] = {
      'Items': [
        for (final id in ['e3', 'e1', 'e2']) newItem(id),
      ],
    };
    return (ctx, Comeback(store: store, accountId: accountId, player: ctx.sut, logger: ctx.logger));
  }

  Future<(TestContext, Comeback)> watch() async {
    final (ctx, sut) = start();
    await ctx.sut.playAll([
      for (final id in ['e1', 'e2', 'e3']) BaseItemDto(newItem(id)),
    ], start: 1);
    await ctx.playUpTo(_place);
    return (ctx, sut);
  }

  test('brings back what was on when the app went away, paused at the same place', () async {
    final (before, away) = await watch();
    await before.sut.suspend();
    await away.leave();

    final (ctx, sut) = start();
    await sut.startAgain();

    expect((ctx.queued, ctx.playing), ('e1 e2 e3', 'e2'));
    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);
    expect(ctx.sut.playback.position.value, _place);
    await ctx.sut.unpause();
    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
  });

  for (final (what, left, found, isAt, playing) in [
    ('that is lined up twice', ['e1', 'e2', 'e1'], ['e1', 'e2'], 2, 'e1'),
    ('behind one that was deleted', ['e1', 'e3', 'e2'], ['e2', 'e3'], 1, 'e2'),
  ]) {
    test('finds the place of a title $what', () async {
      final (before, away) = start();
      await before.sut.playAll([for (final id in left) BaseItemDto(newItem(id))], start: 2);
      await before.playUpTo(_place);
      await away.leave();
      final (ctx, sut) = start();
      ctx.server.answers['GET /Items'] = {
        'Items': [for (final id in found) newItem(id)],
      };

      await sut.startAgain();

      expect((ctx.sut.queue.state.value.index, ctx.playing), (isAt, playing));
    });
  }

  group('a film in parts', () {
    (TestContext, Comeback) startWithParts({bool areListed = false}) {
      final (ctx, sut) = start();
      final film = {...newItem('e1', type: 'Movie'), 'PartCount': 3};
      final parts = [
        for (final id in ['p2', 'p3']) newItem(id, type: 'Video'),
      ];
      final last = newItem('e3', type: 'Movie');
      ctx.server.answers.addAll({
        for (final item in [film, ...parts, last]) ...{
          'GET /Items/${item['Id']}': item,
          'POST /Items/${item['Id']}/PlaybackInfo': {'PlaySessionId': item['Id'], 'MediaSources': item['MediaSources']},
        },
        'GET /Items': {
          'Items': [film, if (areListed) ...parts, last],
        },
        'GET /Videos/e1/AdditionalParts': {'Items': parts},
      });
      return (ctx, sut);
    }

    Future<void> leaveIn(String part) async {
      final (ctx, sut) = startWithParts();
      await ctx.sut.playAll([
        for (final id in ['e1', 'e3']) BaseItemDto(newItem(id, type: 'Movie')),
      ]);
      await pumpEventQueue();
      while (ctx.playing != part) {
        await ctx.finishItem();
      }
      await ctx.playUpTo(_place);
      await sut.leave();
    }

    for (final areListed in [true, false]) {
      for (final part in ['e1', 'p2', 'p3']) {
        test('comes back in $part where the server ${areListed ? 'lists' : 'does not list'} the others', () async {
          await leaveIn(part);

          final (ctx, sut) = startWithParts(areListed: areListed);
          await sut.startAgain();
          await pumpEventQueue();

          expect((ctx.queued, ctx.playing), ('e1 p2 p3 e3', part));
          expect(ctx.sut.playback.position.value, _place);
        });
      }
    }

    test('has each of them once, also after going back to the first', () async {
      await leaveIn('p2');
      final (ctx, sut) = startWithParts();
      await sut.startAgain();

      await ctx.sut.goTo(ctx.sut.queue.state.value.before);
      await pumpEventQueue();

      expect((ctx.queued, ctx.playing), ('e1 p2 p3 e3', 'e1'));
    });

    test('stays away when the part that was on is gone', () async {
      await leaveIn('p2');
      final (ctx, sut) = startWithParts();
      ctx.server.answers['GET /Videos/e1/AdditionalParts'] = {'Items': <Object>[]};

      await sut.startAgain();

      expect(ctx.phase, QueuePhase.idle);
    });
  });

  test('brings back what the server leaves out of its lists, such as the second version of a film', () async {
    final (_, away) = await watch();
    await away.leave();
    final (ctx, sut) = start();
    ctx.server.answers['GET /Items'] = {
      'Items': [newItem('e1'), newItem('e3')],
    };

    await sut.startAgain();

    expect((ctx.queued, ctx.playing), ('e1 e2 e3', 'e2'));
  });

  test('asks once for what was on', () async {
    final (before, away) = start();
    await before.sut.playAll([BaseItemDto(newItem('e1'))]);
    await before.playUpTo(_place);
    await away.leave();
    final (ctx, sut) = start();

    await sut.startAgain();

    expect(ctx.playing, 'e1');
    expect(ctx.server.to('/Items'), isEmpty);
    expect(ctx.server.to('/Items/e1'), hasLength(1));
  });

  test('keeps the part, the tracks and the version', () {
    const left = Halfway(
      itemIds: ['e1'],
      index: 0,
      partId: 'p2',
      position: _place,
      tracks: TrackChoice(sourceId: 'v2', audioIndex: 3, subtitleIndex: -1),
    );

    final read = Halfway.fromJson(left.toJson());

    expect(read.toJson(), left.toJson());
    expect(read.partId, 'p2');
    expect(read.tracks.sourceId, 'v2');
    expect(read.tracks.subtitleIndex, -1);
  });

  test('brings it back once', () async {
    final (_, away) = await watch();
    await away.leave();
    await start().$2.startAgain();

    final (ctx, sut) = start();
    await sut.startAgain();

    expect(ctx.phase, QueuePhase.idle);
  });

  test('is gone once someone else came first', () async {
    final (_, away) = await watch();
    await away.leave();
    final (other, theirs) = start(accountId: 'q');
    await theirs.startAgain();
    expect(other.phase, QueuePhase.idle);

    final (ctx, sut) = start();
    await sut.startAgain();

    expect(ctx.phase, QueuePhase.idle);
  });

  test('shows the film again where the app was only away, and keeps nothing', () async {
    final (ctx, sut) = await watch();
    await ctx.sut.suspend();
    await sut.leave();
    expect(store.values, isNotEmpty);
    ctx.sut.resume();

    await sut.comeBack();

    expect(store.values, isEmpty);
    expect(ctx.player.sessions, hasLength(2));
    expect(ctx.player.sessions.first.log.last, 'close');
    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);
    expect(ctx.sut.playback.position.value, _place);
    expect(ctx.player.current.log, isNot(contains('play')));
  });

  for (final (what, prepare) in <(String, Future<void> Function(TestContext ctx))>[
    ('what is still on', (ctx) async {}),
    ('what was stopped', (ctx) => ctx.sut.stop()),
    (
      'what a group watches',
      (ctx) async {
        ctx.sut.director = FakeDirector();
        await ctx.sut.suspend();
      },
    ),
  ]) {
    test('opens $what no second time', () async {
      final (ctx, sut) = await watch();
      await prepare(ctx);

      await sut.comeBack();

      expect(ctx.player.sessions, hasLength(1));
    });
  }

  for (final (what, change) in <(String, Future<void> Function(TestContext ctx))>[
    ('what was stopped', (ctx) => ctx.sut.stop()),
    ('what nobody is to know of', (ctx) async => ctx.sut.isUnnoted.value = true),
    ('what a group watches', (ctx) async => ctx.sut.director = FakeDirector()),
    ('an episode that is over', (ctx) => ctx.finishItem()),
  ]) {
    test('does not keep $what', () async {
      final (ctx, sut) = await watch();
      await change(ctx);

      await sut.leave();

      expect(store.values, isEmpty);
    });
  }

  test('keeps no channel, which goes on without anyone, and opens it only when asked', () async {
    final (ctx, sut) = start();
    final sources = [
      {'Id': 't', 'IsInfiniteStream': true, 'SupportsTranscoding': true, 'TranscodingUrl': '/videos/t/master.m3u8'},
    ];
    final channel = {...newItem('e1', type: 'TvChannel'), 'MediaSources': sources};
    ctx.server.answers['GET /Items/e1'] = channel;
    ctx.server.answers['POST /Items/e1/PlaybackInfo'] = {'PlaySessionId': 'e1', 'MediaSources': sources};
    await ctx.sut.play(BaseItemDto(channel));
    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    await ctx.sut.suspend();

    await sut.leave();
    expect(store.values, isEmpty);
    await sut.comeBack();

    expect(ctx.player.sessions, hasLength(1));
  });

  test('keeps no trailer that leads up to a film', () async {
    final (ctx, sut) = start();
    ctx.addIntro();
    await ctx.sut.play(BaseItemDto(newItem('e1')));
    expect((ctx.playing, ctx.sut.playback.state.value.phase), ('i1', PlaybackPhase.playing));

    await sut.leave();

    expect(store.values, isEmpty);
  });

  for (final (what, answer) in [('was deleted', 404), ('cannot be fetched', 500)]) {
    test('opens nothing when it $what', () async {
      final (_, away) = await watch();
      await away.leave();
      final (ctx, sut) = start();
      ctx.server.answers['GET /Items/e2'] = answer;

      await sut.startAgain();

      expect(ctx.phase, QueuePhase.idle);
    });
  }

  test('makes nothing of what it cannot read', () async {
    store.values['left_halfway'] = '{"account": "p", "items": 3';
    final (ctx, sut) = start();

    await sut.startAgain();

    expect(ctx.phase, QueuePhase.idle);
    expect(store.values, isEmpty);
  });

  test('gives way to what someone chose meanwhile', () async {
    final (_, away) = await watch();
    await away.leave();
    final (ctx, sut) = start();
    final coming = sut.startAgain();

    await ctx.sut.playAll([BaseItemDto(newItem('e3'))]);
    await coming;

    expect(ctx.queued, 'e3');
  });
}
