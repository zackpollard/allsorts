import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'queue_player_test.dart' show TestContext, newItem;

void main() {
  const found = RemoteSubtitleInfo({'Id': 'sub1', 'Name': 'Good one'});
  const added = {'Type': 'Subtitle', 'Index': 0, 'Codec': 'subrip', 'IsExternal': true, 'Path': 'e1.eng.srt'};

  final item = BaseItemDto(newItem('e1'));

  late TestContext ctx;
  late HeldTimers timers;
  late SubtitleSearch sut;
  late int arrivals;
  setUp(() async {
    ctx = TestContext();
    timers = HeldTimers();
    final client = ctx.server.client();
    arrivals = 0;
    sut = SubtitleSearch(
      client: client,
      library: Library(client: client, logger: ctx.logger),
      player: ctx.sut,
      logger: ctx.logger,
      onAdded: () => arrivals++,
    );
    ctx.server.answers
      ..['GET /Items/e1/RemoteSearch/Subtitles/eng'] = [found.json]
      ..['POST /Items/e1/RemoteSearch/Subtitles/sub1'] = 204
      ..['GET /Videos/e1/e1/Subtitles/0/0/Stream.js'] = {'TrackEvents': <Object>[]};
    await ctx.sut.play(item);
  });

  Future<bool> add() => timers.run(() => sut.add(item, item.mediaSources.single, found));

  void addFile() {
    final item = newItem('e1');
    final source = (item['MediaSources']! as List<Object?>).single! as Map<String, Object?>;
    ctx.server.answers['GET /Items/e1'] = {
      ...item,
      'MediaSources': [
        {
          ...source,
          'MediaStreams': [added],
        },
      ],
    };
  }

  test('finds what fits the version, and starts the next search in the same language', () async {
    expect((await sut.find(item.mediaSources.single, 'eng')).single.name, 'Good one');
    expect(sut.lastLanguage, 'eng');
  });

  test('puts what was made for this very file first, and leaves the rest in the order of the server', () async {
    ctx.server.answers['GET /Items/e1/RemoteSearch/Subtitles/eng'] = [
      {'Id': 'often', 'IsHashMatch': false},
      {'Id': 'exact', 'IsHashMatch': true},
      {'Id': 'seldom'},
    ];

    final results = await sut.find(item.mediaSources.single, 'eng');

    expect([for (final result in results) result.id], ['exact', 'often', 'seldom']);
  });

  test('shows the new subtitles once the server has noticed them', () async {
    final done = add();
    await pumpEventQueue();
    timers.fire();
    await pumpEventQueue();
    expect(ctx.sut.playback.state.value.subtitleIndex, isNull);

    addFile();
    timers.fire();

    expect(await done, isTrue);
    expect(ctx.sut.playback.state.value.subtitleIndex, 0);
    expect(ctx.player.sessions, hasLength(1));
  });

  test('leaves the next episode alone when it has started meanwhile', () async {
    final done = add();
    await pumpEventQueue();
    await ctx.sut.next();
    addFile();
    timers.fire();

    expect(await done, isTrue);
    expect(ctx.playing, 'e2');
    expect(ctx.sut.playback.state.value.subtitleIndex, isNull);
  });

  test('says that something was added for a video that does not play', () async {
    await ctx.sut.playback.stop();
    final done = add();
    await pumpEventQueue();
    addFile();
    timers.fire();

    expect(await done, isTrue);
    expect(arrivals, 1);
    expect(ctx.sut.playback.state.value.subtitleIndex, isNull);
  });

  test('says that the subtitles are kept when only looking for them fails', () async {
    final done = add();
    await pumpEventQueue();
    ctx.server.answers['GET /Items/e1'] = const ServerUnreachable('');
    timers.fire();

    expect(await done, isFalse);
    expect(ctx.logger.errors.last, startsWith('Could not see whether the subtitles arrived'));
  });

  test('fails when the server does not take them', () async {
    ctx.server.answers['POST /Items/e1/RemoteSearch/Subtitles/sub1'] = 500;

    await expectLater(add(), throwsA(isA<RequestRejected>()));
  });

  test('gives up when the server does not notice', () async {
    final done = add();
    for (var tries = 0; tries < subtitleArrivalTries; tries++) {
      await pumpEventQueue();
      timers.fire();
    }

    expect(await done, isFalse);
  });
}
