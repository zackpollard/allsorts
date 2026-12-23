import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _end = 'DELETE /Videos/ActiveEncodings';
const _report = 'POST /Sessions/Playing/Stopped';
const _close = 'POST /LiveStreams/Close';
const _withoutAnswer = <Object?>[401, 404, 500, ServerUnreachable('')];

const _film = MediaSourceInfo({'Id': 'source1'});
const _channel = MediaSourceInfo({
  'Id': 'source1',
  'LiveStreamId': 'tuner1',
  'Path': 'http://10.0.0.5:8096/LiveTv/LiveStreamFiles/abc/stream.ts',
});
const _unsharedChannel = MediaSourceInfo({
  'Id': 'source1',
  'LiveStreamId': 'tuner1',
  'Path': 'http://provider/one.m3u8',
});

PlaybackSnapshot _newSnapshot({
  PlayMethod method = PlayMethod.transcode,
  MediaSourceInfo source = _film,
  UserItemDataDto? marks,
  bool isLeftEarly = false,
}) => PlaybackSnapshot(
  itemId: 'item1',
  plan: PlaybackPlan(uri: Uri.parse('http://server/video'), method: method, playSessionId: 'session1', source: source),
  position: const Duration(minutes: 1),
  isPaused: false,
  audioIndex: null,
  subtitleIndex: null,
  marks: marks,
  isLeftEarly: isLeftEarly,
);

class _Context {
  final server = FakeServer({
    'POST /Sessions/Playing': 204,
    _end: 204,
    _report: 204,
    _close: 204,
    'GET /Items/item1': {
      'Id': 'item1',
      'UserData': {'Played': true},
    },
    'DELETE /UserPlayedItems/item1': <String, Object?>{},
  });
  final changes = <LibraryChange>[];
  late final sut = PlaybackReporter(
    client: server.client(),
    logger: MemoryLogger(),
    queue: PlayQueue(),
    onStopped: changes.add,
  );

  Map<String, Object?> get report => server.to('/Sessions/Playing/Stopped').single.body! as Map<String, Object?>;
}

void main() {
  late _Context ctx;
  setUp(() => ctx = _Context());

  group('the end of a film', () {
    test('has its place noted first, and the page behind it told', () async {
      final ending = ctx.server.answers[_end] = Completer<Object?>();

      unawaited(ctx.sut.stop(_newSnapshot(isLeftEarly: true)));
      await pumpEventQueue();

      expect(ctx.server.changes, [_report, 'DELETE /UserPlayedItems/item1', _end]);
      expect(ctx.changes, hasLength(1));
      ending.complete();
      await ctx.sut.isDone;
      expect(ctx.changes, hasLength(1));
    });

    test('does not have the server clear up before it notes the place', () async {
      await ctx.sut.stop(_newSnapshot());

      expect(ctx.report, isNot(contains('PlaySessionId')));
      expect(ctx.server.to('/Videos/ActiveEncodings').single.uri.queryParameters, {
        'deviceId': 'test',
        'playSessionId': 'session1',
      });
    });

    test('ends the conversion also when the place is not noted', () async {
      ctx.server.answers[_report] = 500;

      await ctx.sut.stop(_newSnapshot());

      expect(ctx.server.changes, [_report, _end]);
      expect(ctx.changes, isEmpty);
    });

    test('ends nothing when the file was played as it is', () async {
      await ctx.sut.stop(_newSnapshot(method: PlayMethod.directPlay));

      expect(ctx.server.changes, [_report]);
    });

    for (final answer in _withoutAnswer) {
      test('is noted when the conversion does not end: $answer', () async {
        ctx.server.answers[_end] = answer;

        await ctx.sut.stop(_newSnapshot());
        await ctx.sut.progress(_newSnapshot());

        expect(ctx.changes, hasLength(1));
        expect(ctx.server.changes, [_report, _end, 'POST /Sessions/Playing']);
      });
    }
  });

  group('the end of a channel', () {
    test('gives the tuner back once nothing reads from it any more', () async {
      final ending = ctx.server.answers[_end] = Completer<Object?>();

      unawaited(ctx.sut.stop(_newSnapshot(source: _channel)));
      await pumpEventQueue();
      expect(ctx.server.changes, [_end]);
      ending.complete();
      await ctx.sut.isDone;

      expect(ctx.server.changes, [_end, _report]);
      expect(ctx.report, allOf(containsPair('LiveStreamId', 'tuner1'), containsPair('PlaySessionId', 'session1')));
      expect(ctx.changes, hasLength(1));
    });

    test('waits until the server has cleared up when the converter has a line of its own', () async {
      await ctx.sut.stop(_newSnapshot(source: _unsharedChannel));

      expect(ctx.server.changes, [_report]);
      expect(ctx.report, allOf(containsPair('LiveStreamId', 'tuner1'), containsPair('PlaySessionId', 'session1')));
      expect(ctx.changes, hasLength(1));
    });

    for (final answer in _withoutAnswer) {
      test('leaves the conversion to the report when it does not end: $answer', () async {
        ctx.server.answers[_end] = answer;

        await ctx.sut.stop(_newSnapshot(source: _channel, isLeftEarly: true));

        expect(ctx.server.changes, [_end, _report, 'DELETE /UserPlayedItems/item1']);
        expect(ctx.report, containsPair('PlaySessionId', 'session1'));
        expect(ctx.changes, hasLength(1));
      });
    }
  });

  group('tells what the server has noted something about', () {
    const series = BaseItemDto({
      'Id': 'series1',
      'Type': 'Series',
      'UserData': {'Key': '305074'},
    });
    const others = [
      BaseItemDto({'Id': 'item2'}),
      BaseItemDto({
        'Id': 'series2',
        'Type': 'Series',
        'UserData': {'Key': '305075'},
      }),
    ];

    test('with the series that says how many episodes are left', () async {
      await ctx.sut.stop(_newSnapshot(marks: const UserItemDataDto({'Key': '305074001002'})));

      final change = ctx.changes.single;
      expect(
        change.isAbout(const [
          BaseItemDto({'Id': 'item1'}),
        ]),
        isTrue,
      );
      expect(change.isAbout(const [series]), isTrue);
      expect(change.isAbout(others), isFalse);
      expect(change.isContent, isFalse);
    });

    test('by its id alone when it has several versions', () async {
      await ctx.sut.stop(_newSnapshot());

      expect(
        ctx.changes.single.isAbout(const [
          BaseItemDto({'Id': 'item1'}),
        ]),
        isTrue,
      );
      expect(ctx.changes.single.isAbout(const [series, ...others]), isFalse);
    });

    test('when it is taken back, because nobody is to know of it any more', () async {
      await ctx.sut.start(_newSnapshot());
      ctx.sut.isUnnoted.value = true;

      await ctx.sut.stop(_newSnapshot());

      expect(
        ctx.changes.single.isAbout(const [
          BaseItemDto({'Id': 'item1'}),
        ]),
        isTrue,
      );
    });
  });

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
        ('film', _film, [_end]),
        ('channel', _channel, [_end, _close]),
        ('channel with a line of its own', _unsharedChannel, [_report, _close]),
      ]) {
        test('$name: a $kind', () async {
          await end(ctx.sut, _newSnapshot(source: source));

          expect(ctx.server.changes, order);
          expect(ctx.changes, isEmpty);
        });
      }

      test('$name: nothing of a file that was played as it is', () async {
        await end(ctx.sut, _newSnapshot(method: PlayMethod.directPlay));

        expect(ctx.server.changes, isEmpty);
      });
    }

    test('a channel by its number, and names no title', () async {
      await ctx.sut.abandon(_newSnapshot(source: _unsharedChannel).plan);

      expect(ctx.report, {'PlaySessionId': 'session1', 'Failed': true});
      expect(ctx.server.to('/LiveStreams/Close').single.uri.queryParameters, {'liveStreamId': 'tuner1'});
    });

    for (final answer in _withoutAnswer) {
      test('a channel whose conversion does not end: $answer', () async {
        ctx.server.answers[_end] = answer;

        await ctx.sut.abandon(_newSnapshot(source: _channel).plan);

        expect(ctx.server.changes, [_end, _close]);
      });
    }
  });
}
