import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' as playback;
import 'queue_player_test.dart' as queue;

const _minute = Duration(minutes: 1);

/// A film or an episode as a file on the server, with two tracks of sound.
Map<String, Object?> _newItem(String id, {String type = 'Movie', Map<String, Object?> source = const {}}) => {
  ...queue.newItem(id, type: type),
  'MediaSources': [
    {
      ...(queue.newItem(id)['MediaSources']! as List<Object?>).single! as Map<String, Object?>,
      'Protocol': 'File',
      'Size': 1000,
      'DefaultAudioStreamIndex': 1,
      'MediaStreams': [
        {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'Language': 'eng'},
        {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'Language': 'dan'},
      ],
      ...source,
    },
  ],
};

class _Route implements ServerRoute {
  @override
  Uri address = Uri.parse('http://home');

  @override
  Future<T> reach<T>(Future<T> Function() ask, {bool isRepeatable = true, bool isLasting = false}) => ask();

  @override
  Future<void> confirm() async {}
}

class _TestContext extends queue.TestContext {
  _TestContext({String type = 'Movie'}) : this._(type, _Route());

  _TestContext._(String type, this.route) : super(type: type, route: route) {
    person.isCinemaModeOn.value = false;
    server.answers['GET /System/Endpoint'] = {'IsInNetwork': true};
    for (final id in ['e1', 'e2', 'e3']) {
      final known = _newItem(id, type: type);
      server.answers['GET /Items/$id'] = known;
      server.answers['POST /Items/$id/PlaybackInfo'] = {'PlaySessionId': id, 'MediaSources': known['MediaSources']};
    }
  }

  final _Route route;

  late final film = BaseItemDto(_newItem('e1'));

  /// What the server was asked about titles and how to play them, since the last look.
  List<String> takeQuestions() {
    final asked = [
      for (final ApiRequest(:method, :uri) in server.requests)
        if (uri.path.startsWith('/Items')) '$method ${uri.path}',
    ];
    server.requests.clear();
    return asked;
  }

  /// The sound that the server was last asked to play this with.
  Object? soundAskedFor(String id) => (server.to('/Items/$id/PlaybackInfo').last.body! as Map)['AudioStreamIndex'];
}

const _asksForFilm = ['GET /Items/e1', 'POST /Items/e1/PlaybackInfo'];

void main() {
  group('a film from its page', () {
    test('has both questions asked at once', () async {
      final ctx = _TestContext();
      final held = ctx.server.answers['GET /Items/e1'] = Completer<Object?>();

      final started = ctx.sut.play(ctx.film);
      await pumpEventQueue();

      expect(ctx.takeQuestions(), _asksForFilm);
      expect(ctx.player.sessions, isEmpty, reason: 'only the title as it is now says whether that was right');
      held.complete(_newItem('e1'));
      await started;
      expect(ctx.takeQuestions(), isEmpty);
      expect(ctx.player.current.uri.path, '/Videos/e1/stream.mkv');
    });

    test('asks again how to play what has become another file', () async {
      final ctx = _TestContext();
      ctx.server.answers['GET /Items/e1'] = _newItem('e1', source: {'Size': 2000, 'DefaultAudioStreamIndex': 2});

      await ctx.sut.play(ctx.film);

      expect(ctx.takeQuestions(), [..._asksForFilm, 'POST /Items/e1/PlaybackInfo']);
      expect(ctx.sut.playback.state.value.audioIndex, 2);
      expect(ctx.player.sessions, hasLength(1));
    });

    test('asks how to play it only once the line was tested', () async {
      final ctx = _TestContext();
      ctx.server.answers['GET /System/Endpoint'] = {'IsInNetwork': false};
      final test = ctx.server.answers['GET /Playback/BitrateTest'] = Completer<Object?>();

      final started = ctx.sut.play(ctx.film);
      await pumpEventQueue();
      expect(ctx.takeQuestions(), ['GET /Items/e1']);
      test.complete(null);
      await started;

      expect(ctx.takeQuestions(), ['POST /Items/e1/PlaybackInfo']);
    });

    for (final (name, source) in [
      ('a stream from elsewhere', {'Protocol': 'Http', 'IsRemote': true}),
      ('what has to be opened', {'RequiresOpening': true}),
      ('what is still being recorded', {'IsInfiniteStream': true}),
      ('what the server knows nothing about', {'MediaStreams': <Object>[]}),
    ]) {
      test('asks nothing beforehand about $name', () async {
        final ctx = _TestContext();
        final item = _newItem('e1', source: source);
        ctx.server.answers['GET /Items/e1'] = item;

        await ctx.sut.prepare(BaseItemDto(item));

        expect(ctx.takeQuestions(), ['GET /Items/e1']);
        await ctx.sut.play(BaseItemDto(item));
        expect(ctx.takeQuestions(), ['POST /Items/e1/PlaybackInfo']);
      });
    }

    test('asks nothing beforehand about a channel', () async {
      final ctx = _TestContext();
      final channel = BaseItemDto.of(id: 'c1', type: BaseItemKind.tvChannel);

      await ctx.sut.prepare(channel);
      ctx.sut.playback.askBeforehand(channel);

      expect(ctx.server.requests, isEmpty);
    });
  });

  group('prepare', () {
    test('leaves nothing to ask', () async {
      final ctx = _TestContext();

      await ctx.sut.prepare(ctx.film);
      expect(ctx.takeQuestions(), _asksForFilm);
      ctx.server.answers.removeWhere((question, _) => question.contains('/Items/'));
      await ctx.sut.play(ctx.film, from: _minute);

      expect(ctx.takeQuestions(), isEmpty);
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
      expect(ctx.player.current.position, _minute, reason: 'where to go on is never something from before');
    });

    test('is good for one start', () async {
      final ctx = _TestContext();
      await ctx.sut.prepare(ctx.film);
      await ctx.sut.play(ctx.film);
      ctx.takeQuestions();

      await ctx.sut.play(ctx.film);

      expect(ctx.takeQuestions(), _asksForFilm);
    });

    test('has the trailers ready that come before a film', () async {
      final ctx = _TestContext()..addIntro();
      ctx.person.isCinemaModeOn.value = true;
      await ctx.sut.prepare(ctx.film);
      expect(ctx.takeQuestions(), ['GET /Items/e1/Intros', ..._asksForFilm]);
      ctx.server.answers['GET /Items/e1/Intros'] = 500;

      await ctx.sut.play(ctx.film);

      expect(ctx.playing, 'i1');
    });

    test('asks for no trailers where someone goes on in the middle', () async {
      final ctx = _TestContext()..addIntro();
      ctx.person.isCinemaModeOn.value = true;

      await ctx.sut.prepare(ctx.film, from: _minute);

      expect(ctx.takeQuestions(), _asksForFilm);
    });

    test('does not test the line', () async {
      final ctx = _TestContext();
      ctx.server.answers['GET /System/Endpoint'] = {'IsInNetwork': false};

      await ctx.sut.prepare(ctx.film);

      expect(ctx.server.requests.map((request) => request.uri.path), ['/Items/e1', '/System/Endpoint']);
    });

    test('waits until the server has heard where the last video stopped', () async {
      final ctx = _TestContext();
      await ctx.sut.play(ctx.film);
      final held = ctx.server.answers['POST /Sessions/Playing/Stopped'] = Completer<Object?>();
      await ctx.sut.stop();
      ctx.takeQuestions();

      final prepared = ctx.sut.prepare(ctx.film);
      await pumpEventQueue();
      expect(ctx.takeQuestions(), isEmpty);
      held.complete(null);
      await prepared;

      expect(ctx.takeQuestions(), _asksForFilm);
    });

    test('is of no consequence when it fails', () async {
      final ctx = _TestContext();
      final answer = ctx.server.answers['GET /Items/e1'];
      ctx.server.answers['GET /Items/e1'] = const ServerUnreachable('');
      await ctx.sut.prepare(ctx.film);
      expect(ctx.logger.errors, isEmpty);
      ctx.server.answers['GET /Items/e1'] = answer;

      await ctx.sut.play(ctx.film);

      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    group('is dropped when', () {
      for (final (name, change, asked) in <(String, void Function(_TestContext), List<String>)>[
        ('something in the library has changed', (ctx) => ctx.library.markChanged(), ['GET /Items/e1']),
        ('someone changed a setting of theirs', (ctx) => ctx.profile.user.value = UserDto.of(), ['GET /Items/e1']),
        ('it was too long ago', (ctx) => ctx.now = ctx.now.add(earlyAnswerLifetime), _asksForFilm),
        (
          'someone chose another quality',
          (ctx) => ctx.device.quality.value = const Quality.upTo(4000000),
          ['POST /Items/e1/PlaybackInfo'],
        ),
        (
          'the server is at another address',
          (ctx) => ctx.route.address = Uri.parse('http://outside'),
          ['POST /Items/e1/PlaybackInfo'],
        ),
      ]) {
        test(name, () async {
          final ctx = _TestContext();
          await ctx.sut.prepare(ctx.film);
          ctx.takeQuestions();

          change(ctx);
          await ctx.sut.play(ctx.film);

          expect(ctx.takeQuestions(), asked);
          expect(ctx.player.current.uri.host, ctx.route.address.host);
        });
      }

      test('someone chose another track', () async {
        final ctx = _TestContext();
        await ctx.sut.prepare(ctx.film);
        ctx.takeQuestions();

        await ctx.sut.play(ctx.film, tracks: const TrackChoice(audioIndex: 2));

        expect(ctx.soundAskedFor('e1'), 2);
        expect(ctx.takeQuestions(), ['POST /Items/e1/PlaybackInfo']);
      });
    });
  });

  group('askBeforehand knows', () {
    Future<void> check(playback.TestContext ctx) async {
      final source = ctx.item.mediaSources.single;
      final file = BaseItemDto({
        ...ctx.item.json,
        'MediaSources': [
          {...source.json, 'Protocol': 'File'},
        ],
      });

      ctx.sut.askBeforehand(file, measuredBitrate: 8000000);
      await ctx.sut.start(file, measuredBitrate: 8000000);

      expect(ctx.bodies('/Items/item1/PlaybackInfo'), hasLength(1));
      expect(ctx.phase, PlaybackPhase.playing);
    }

    test('the files that this device refused before', () async {
      final refused = RefusedFiles(MemoryStore());
      final ctx = playback.TestContext(refused: refused);
      refused.learn(ctx.item.mediaSources.single, Delivery.repackaged);

      await check(ctx);

      expect(ctx.bodies('/Items/item1/PlaybackInfo').single, containsPair('EnableDirectPlay', false));
    });

    test('the videos in HDR that this device shows without it', () async {
      final ranges = ShownRanges(MemoryStore());
      final ctx = playback.TestContext(
        ranges: ranges,
        video: const {'Codec': 'vp9', 'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'},
      );
      ranges.learn(ctx.item.mediaSources.single, isBright: false);

      await check(ctx);

      expect(ctx.bodies('/Items/item1/PlaybackInfo').single, containsPair('AllowVideoStreamCopy', false));
    });
  });

  group('the next episode', () {
    const offered = Duration(minutes: 19, seconds: 35);
    const asksForNext = ['GET /Items/e2', 'POST /Items/e2/PlaybackInfo'];

    Future<_TestContext> newWatched() async {
      final ctx = _TestContext(type: 'Episode');
      await ctx.sut.play(BaseItemDto(_newItem('e1', type: 'Episode')), tracks: const TrackChoice(audioIndex: 2));
      await ctx.playUpTo(const Duration(minutes: 5));
      ctx.takeQuestions();
      return ctx;
    }

    test('is asked about when it is offered, and then starts at once', () async {
      final ctx = await newWatched();

      await ctx.playUpTo(offered);
      expect(ctx.sut.offer.value, isA<NextOffer>());
      expect(ctx.soundAskedFor('e2'), 2);
      expect(ctx.takeQuestions(), asksForNext);
      await ctx.playUpTo(offered + const Duration(seconds: 1));
      expect(ctx.takeQuestions(), isEmpty);
      await ctx.sut.acceptOffer();
      await pumpEventQueue();

      expect(ctx.playing, 'e2');
      expect(ctx.takeQuestions(), isEmpty);
    });

    test('is asked about when it is announced', () async {
      final ctx = await newWatched();
      ctx.person.isNextOffered.value = false;

      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);
      expect(ctx.takeQuestions(), asksForNext);
      await ctx.sut.next();

      expect(ctx.playing, 'e2');
      expect(ctx.takeQuestions(), isEmpty);
    });

    test('is asked about again when other sound was chosen meanwhile', () async {
      final ctx = await newWatched();
      await ctx.playUpTo(offered);
      ctx.takeQuestions();

      await ctx.sut.selectAudio(1);
      await ctx.sut.acceptOffer();
      await pumpEventQueue();

      expect(ctx.soundAskedFor('e2'), 1);
      expect(ctx.takeQuestions(), ['POST /Items/e2/PlaybackInfo']);
    });
  });
}
