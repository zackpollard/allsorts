import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _report = 'POST /Sessions/Playing/Stopped';
const _close = 'POST /LiveStreams/Close';

const _film = MediaSourceInfo({'Id': 'source1'});
const _channel = MediaSourceInfo({'Id': 'source1', 'LiveStreamId': 'tuner1'});

PlaybackSnapshot _newSnapshot({PlayMethod method = PlayMethod.transcode, MediaSourceInfo source = _film}) =>
    PlaybackSnapshot(
      itemId: 'item1',
      plan: PlaybackPlan(
        uri: Uri.parse('http://server/video'),
        method: method,
        playSessionId: 'session1',
        source: source,
      ),
      position: const Duration(minutes: 1),
      isPaused: false,
      audioIndex: null,
      subtitleIndex: null,
    );

class _Context {
  final server = FakeServer({_report: 204, _close: 204});
  var stops = 0;
  late final sut = PlaybackReporter(
    client: server.client(),
    logger: MemoryLogger(),
    queue: PlayQueue(),
    onStopped: () => stops++,
  );

  Map<String, Object?> get report => server.to('/Sessions/Playing/Stopped').single.body! as Map<String, Object?>;
}

void main() {
  late _Context ctx;
  setUp(() => ctx = _Context());

  group('gives back', () {
    for (final (name, end) in [
      ('what never started', (PlaybackReporter sut, PlaybackSnapshot snapshot) => sut.abandon(snapshot.plan)),
      (
        'what nobody is to know of',
        (PlaybackReporter sut, PlaybackSnapshot snapshot) {
          sut.isUnnoted.value = true;
          return sut.stop(snapshot);
        },
      ),
    ]) {
      for (final (kind, source, order) in [
        ('film', _film, [_report]),
        ('channel', _channel, [_report, _close]),
      ]) {
        test('$name: a $kind', () async {
          await end(ctx.sut, _newSnapshot(source: source));

          expect(ctx.server.changes, order);
          expect(ctx.stops, 0);
        });
      }

      test('$name: nothing of a file that was played as it is', () async {
        await end(ctx.sut, _newSnapshot(method: PlayMethod.directPlay));

        expect(ctx.server.changes, isEmpty);
      });
    }

    test('a channel by its number, and names no title', () async {
      await ctx.sut.abandon(_newSnapshot(source: _channel).plan);

      expect(ctx.report, {'PlaySessionId': 'session1', 'Failed': true});
      expect(ctx.server.to('/LiveStreams/Close').single.uri.queryParameters, {'liveStreamId': 'tuner1'});
    });
  });
}
