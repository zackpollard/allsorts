import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'queue_player_test.dart' show TestContext, newItem;

void main() {
  const found = RemoteSubtitleInfo({'Id': 'sub1', 'Name': 'Good one'});
  const added = {'Type': 'Subtitle', 'Index': 0, 'Codec': 'subrip', 'IsExternal': true, 'Path': 'e1.eng.srt'};

  late TestContext ctx;
  late HeldTimers timers;
  late SubtitleSearch sut;
  setUp(() async {
    ctx = TestContext();
    timers = HeldTimers();
    final client = ctx.server.client();
    sut = SubtitleSearch(
      client: client,
      library: Library(client: client, logger: ctx.logger),
      playback: ctx.sut.playback,
    );
    ctx.server.answers
      ..['GET /Items/e1/RemoteSearch/Subtitles/eng'] = [found.json]
      ..['POST /Items/e1/RemoteSearch/Subtitles/sub1'] = 204
      ..['GET /Videos/e1/e1/Subtitles/0/0/Stream.js'] = {'TrackEvents': <Object>[]};
    await ctx.sut.play(BaseItemDto(newItem('e1')));
  });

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

  test('finds what fits the version that plays', () async {
    expect((await sut.find('eng')).single.name, 'Good one');
  });

  test('shows the new subtitles once the server has noticed them', () async {
    final done = timers.run(() => sut.add(found));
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
    final done = timers.run(() => sut.add(found));
    await pumpEventQueue();
    await ctx.sut.next();
    addFile();
    timers.fire();

    expect(await done, isTrue);
    expect(ctx.playing, 'e2');
    expect(ctx.sut.playback.state.value.subtitleIndex, isNull);
  });

  test('gives up when the server does not notice', () async {
    final done = timers.run(() => sut.add(found));
    for (var tries = 0; tries < subtitleArrivalTries; tries++) {
      await pumpEventQueue();
      timers.fire();
    }

    expect(await done, isFalse);
  });
}
