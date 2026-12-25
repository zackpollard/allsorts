import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'growing_session_test.dart' show FakeRelay;
import 'playback_test.dart' show FakePlayer, TestContext, testCapabilities;

const _channel = BaseItemDto({
  'Id': 'item1',
  'Type': 'TvChannel',
  'MediaType': 'Video',
  'MediaSources': [
    {'Id': 'item1', 'Type': 'Placeholder', 'IsInfiniteStream': true},
  ],
});

final _opened = _open('http://10.0.0.5:8096/LiveTv/LiveStreamFiles/abc/stream.ts');

/// The converter of the server fetches this one itself.
final _openedAlone = _open('http://10.0.0.9/channel/1.m3u8');

Map<String, Object?> _open(String path) => {
  'PlaySessionId': 'session1',
  'MediaSources': [
    {
      'Id': 'live1',
      'LiveStreamId': 'tuner1',
      'Path': path,
      'IsInfiniteStream': true,
      'Container': 'ts',
      'SupportsDirectPlay': true,
      'TranscodingUrl': '/videos/item1/master.m3u8?ApiKey=token',
    },
  ],
};

class _RefusingPlayer extends FakePlayer {
  int refusals = 1;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async =>
      refusals-- > 0 ? throw const PlayerException('busy') : super.open(uri, isGrowing: isGrowing, picture: picture);
}

class _RefusingContext extends TestContext {
  _RefusingContext() : super(playbackInfo: _opened);

  @override
  final player = _RefusingPlayer();
}

/// Goes to a channel that does not open the first time.
Future<void> _startInTwoGoes(TestContext ctx) async {
  final timers = HeldTimers();
  unawaited(timers.run(() => ctx.sut.start(_channel)));
  await timers.elapse(Duration.zero);
  await timers.elapse(refusedChannelRest);
}

void main() {
  test('leaves it to the server which stream a channel has', () async {
    final ctx = TestContext(playbackInfo: _opened);

    await ctx.sut.start(_channel);

    expect(ctx.bodies('/Items/item1/PlaybackInfo').single, isNot(contains('MediaSourceId')));
    expect(ctx.phase, PlaybackPhase.playing);
  });

  test('opens the next channel once the last conversion is over and its tuner is back', () async {
    final ctx = TestContext(playbackInfo: _opened);
    await ctx.sut.start(_channel);
    final ending = ctx.server.answers['DELETE /Videos/ActiveEncodings'] = Completer<Object?>();
    final returning = ctx.server.answers['POST /Sessions/Playing/Stopped'] = Completer<Object?>();
    const opened = 'POST /Items/item1/PlaybackInfo';
    Iterable<String> sent() => ctx.server.changes.where((change) => change != 'POST /Sessions/Playing');

    unawaited(ctx.sut.start(_channel));
    await ctx.settle();
    expect(sent(), [opened, 'DELETE /Videos/ActiveEncodings']);
    ending.complete();
    await ctx.settle();
    expect(sent(), [opened, 'DELETE /Videos/ActiveEncodings', 'POST /Sessions/Playing/Stopped']);
    returning.complete();
    await ctx.settle();

    expect(sent().last, opened);
    expect(ctx.phase, PlaybackPhase.playing);
  });

  test('has the picture and the sound converted when a channel cannot be played as it is sent', () async {
    final ctx = TestContext(playbackInfo: _opened);
    ctx.player.failures.add('unsupported');

    await _startInTwoGoes(ctx);

    expect(ctx.phase, PlaybackPhase.playing);
    expect(
      ctx.player.current.uri.queryParameters,
      allOf(containsPair('allowVideoStreamCopy', 'false'), containsPair('allowAudioStreamCopy', 'false')),
    );
  });

  group('a channel that does not open', () {
    late HeldTimers timers;
    late TestContext ctx;

    setUp(() async {
      timers = HeldTimers();
      ctx = TestContext(playbackInfo: _opened)..player.failures.add('refused');
      unawaited(timers.run(() => ctx.sut.start(_channel)));
      await ctx.settle();
    });

    test(
      'is left alone for a moment, in case whoever sends it has not noticed yet that the last line is free',
      () async {
        await timers.elapse(refusedChannelRest - const Duration(milliseconds: 1));
        expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
        expect(ctx.phase, PlaybackPhase.loading);
        await timers.elapse(const Duration(milliseconds: 1));

        expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(2));
        expect(ctx.phase, PlaybackPhase.playing);
      },
    );

    test('is not tried again when someone leaves meanwhile', () async {
      await ctx.sut.stop();
      await timers.elapse(refusedChannelRest);

      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
      expect(ctx.phase, PlaybackPhase.stopped);
    });
  });

  for (final (kind, answer) in [('shared', _opened), ('with a line of its own', _openedAlone)]) {
    group('a channel $kind that the server says no to', () {
      late HeldTimers timers;
      late TestContext ctx;
      bool isConverted() => ctx.player.current.uri.queryParameters['allowVideoStreamCopy'] == 'false';

      /// Goes to a channel that comes after as many tries.
      Future<void> start({required int refusals}) async {
        timers = HeldTimers();
        ctx = TestContext(playbackInfo: answer)..player.serverRefusals = refusals;
        unawaited(timers.run(() => ctx.sut.start(_channel)));
        await ctx.settle();
      }

      Future<void> passTries(int count) async {
        for (var i = 1; i <= count; i++) {
          await timers.elapse(refusedChannelRest * i);
        }
      }

      test('is asked for again as it is, because nothing is wrong with how it is sent', () async {
        await start(refusals: 2);

        await passTries(1);
        expect(ctx.phase, PlaybackPhase.loading);
        await timers.elapse(refusedChannelRest * 2);

        expect(ctx.phase, PlaybackPhase.playing);
        expect(isConverted(), isFalse);
        expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(3));
      });

      test('is converted when it still does not come, in case it is that', () async {
        await start(refusals: 3);

        await passTries(3);

        expect(ctx.phase, PlaybackPhase.playing);
        expect(isConverted(), isTrue);
      });

      test('ends with a word when nothing helps, and has as many tries when someone asks again', () async {
        await start(refusals: 4 + 2);
        await passTries(4);
        expect(ctx.phase, PlaybackPhase.failed);
        expect(ctx.sut.state.value.problem, PlaybackProblem.unplayable);

        unawaited(timers.run(ctx.sut.retry));
        await passTries(2);

        expect(ctx.phase, PlaybackPhase.playing);
        expect(isConverted(), isFalse);
      });
    });
  }

  test('ends what the server only began after someone had left, and gives the channel back once', () async {
    final relay = FakeRelay()..holdPieces = Completer();
    final ctx = TestContext(playbackInfo: _opened, relay: relay);
    unawaited(ctx.sut.start(_channel));
    await ctx.settle();
    await ctx.sut.stop();
    await ctx.settle();
    expect(ctx.server.to('/Videos/ActiveEncodings'), hasLength(1));

    relay.holdPieces!.complete();
    await ctx.settle();

    expect(ctx.server.to('/Videos/ActiveEncodings'), hasLength(2));
    expect(ctx.server.to('/LiveStreams/Close'), hasLength(1));
  });

  test('asks for a stream that can be paused, starting with its first piece', () async {
    final ctx = TestContext(playbackInfo: _opened);

    await ctx.sut.start(_channel);

    final request = PlaybackInfoDto(ctx.bodies('/Items/item1/PlaybackInfo').single);
    expect(request.enableDirectPlay, isFalse);
    expect(request.allowVideoStreamCopy, isTrue);
    expect(request.deviceProfile!.transcodingProfiles.first.minSegments, 1);
    expect(ctx.player.current.uri.path, '/videos/item1/master.m3u8');
  });

  group('a channel that the server cuts into TS comes', () {
    const files = PlaybackCapabilities(
      containers: ['mp4'],
      video: [
        VideoSupport(codec: 'h264'),
        VideoSupport(codec: 'hevc', maxBitDepth: 10),
      ],
      audioCodecs: ['aac'],
      segmentFormat: SegmentFormat.fmp4,
      segmentVideoCodecs: ['h264', 'hevc'],
      segmentAudioCodecs: ['aac'],
    );

    for (final (name, codec, capabilities, container) in [
      ('as it is with H.264', 'h264', files, 'ts'),
      ('in fMP4 with what the player only knows in there', 'hevc', files, 'mp4'),
      ('as it is with what the server converts anyway', 'mpeg2video', files, 'ts'),
      ('as it is to every other player', 'hevc', testCapabilities, 'ts'),
    ]) {
      test(name, () async {
        final source = {
          ...(_opened['MediaSources']! as List).single as Map<String, Object?>,
          'TranscodingUrl': '/videos/item1/master.m3u8?ApiKey=token&SegmentContainer=ts',
          'MediaStreams': [
            {'Type': 'Video', 'Index': 0, 'Codec': codec},
          ],
        };
        final ctx = TestContext(
          playbackInfo: {
            ..._opened,
            'MediaSources': [source],
          },
          capabilities: capabilities,
        );

        await ctx.sut.start(_channel);

        expect(ctx.player.current.uri.queryParameters['SegmentContainer'], container);
      });
    }
  });

  test('goes back to the untouched picture when another quality is chosen', () async {
    final ctx = TestContext(playbackInfo: _opened);
    ctx.player.failures.add('unsupported');
    await _startInTwoGoes(ctx);

    await ctx.sut.setMaxBitrate(8000000);

    final request = PlaybackInfoDto(ctx.bodies('/Items/item1/PlaybackInfo').last);
    expect((request.enableDirectPlay, request.allowVideoStreamCopy), (false, true));
  });

  group('gives the tuner back', () {
    final isReturned = equals([
      {'liveStreamId': 'tuner1'},
    ]);
    Iterable<Object?> returned(TestContext ctx) =>
        ctx.server.to('/LiveStreams/Close').map((request) => request.uri.queryParameters);

    test('when the server tuned in too late', () async {
      final tuning = Completer<Object?>();
      final ctx = TestContext(playbackInfo: tuning);
      unawaited(ctx.sut.start(_channel));
      await ctx.settle();

      await ctx.sut.stop();
      tuning.complete(_opened);
      await ctx.settle();

      expect(returned(ctx), isReturned);
      expect(ctx.player.sessions, isEmpty);
    });

    test('when the server is ready long after whoever watched was told', () async {
      final timers = HeldTimers();
      final tuning = Completer<Object?>();
      final ctx = TestContext(playbackInfo: tuning);
      unawaited(timers.run(() => ctx.sut.start(_channel)));
      await timers.elapse(openingLimit);
      expect((ctx.phase, ctx.sut.state.value.problem), (PlaybackPhase.failed, PlaybackProblem.unplayable));

      await ctx.sut.stop();
      tuning.complete(_opened);
      await ctx.settle();

      expect(returned(ctx), isReturned);
      expect(ctx.player.sessions, isEmpty);
    });

    test('when someone leaves just as the server is ready', () async {
      // Between the answer and the player there are some turns of the event queue, and any of them may bring a key.
      for (var turns = 0; turns < 20; turns++) {
        final tuning = Completer<Object?>();
        final ctx = TestContext(playbackInfo: tuning);
        unawaited(ctx.sut.start(_channel));
        await ctx.settle();

        tuning.complete(_opened);
        for (var turn = 0; turn < turns; turn++) {
          await Future<void>.value();
        }
        await ctx.sut.stop();
        await ctx.settle();

        // One that had started by then is given back with the report of its end.
        final reports = ctx.bodies('/Sessions/Playing/Stopped').where((body) => body['LiveStreamId'] == 'tuner1');
        expect([...returned(ctx), ...reports], hasLength(1), reason: 'after $turns turns');
      }
    });

    test('of a channel that the server offers no way to play, and says so even if that fails', () async {
      final source = {...(_opened['MediaSources']! as List).single as Map<String, Object?>}..remove('TranscodingUrl');
      final ctx = TestContext(
        playbackInfo: {
          'PlaySessionId': 'session1',
          'ErrorCode': 'NotAllowed',
          'MediaSources': [source],
        },
      );
      ctx.server.answers['POST /LiveStreams/Close'] = 500;

      await ctx.sut.start(_channel);

      expect((ctx.phase, ctx.sut.state.value.problem), (PlaybackPhase.failed, PlaybackProblem.notAllowed));
      expect(ctx.server.to('/LiveStreams/Close').single.uri.queryParameters, {'liveStreamId': 'tuner1'});
    });

    test('when the player does not even open', () async {
      final ctx = _RefusingContext();

      await _startInTwoGoes(ctx);

      expect(ctx.phase, PlaybackPhase.playing);
      expect(returned(ctx), isReturned);
    });
  });

  for (final (what, held) in [
    ('take the tuner back', 'POST /Sessions/Playing/Stopped'),
    ('end the last conversion', 'DELETE /Videos/ActiveEncodings'),
  ]) {
    test('asks again when the server took long to $what', () async {
      final timers = HeldTimers();
      final ctx = TestContext(playbackInfo: Sequence([_opened, 500, _opened]));
      final stopping = ctx.server.answers[held] = Completer<Object?>();
      await timers.run(() => ctx.sut.start(_channel));

      unawaited(timers.run(() => ctx.sut.start(_channel)));
      await timers.elapse(tunerReturnLimit);
      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(2));
      expect(ctx.phase, PlaybackPhase.loading);
      stopping.complete();
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(3));
    });
  }

  test('asks again as soon as one of several tuners is back', () async {
    final slow = Completer<Object?>();
    final quick = Completer<Object?>();
    final ctx = TestContext(playbackInfo: Sequence([slow, quick, 500, _opened]));
    for (var i = 0; i < 3; i++) {
      unawaited(ctx.sut.start(_channel));
      await ctx.settle();
    }
    expect(ctx.phase, PlaybackPhase.loading);

    quick.complete(_opened);
    await ctx.settle();

    expect(ctx.phase, PlaybackPhase.playing);
    slow.complete(_opened);
    await ctx.settle();
    expect(ctx.server.to('/LiveStreams/Close'), hasLength(2));
  });

  test('asks again when the only tuner was still on its way back', () async {
    final tuning = Completer<Object?>();
    final ctx = TestContext(playbackInfo: Sequence([tuning, 500, _opened]));
    unawaited(ctx.sut.start(_channel));
    await ctx.settle();

    unawaited(ctx.sut.start(_channel));
    await ctx.settle();
    expect(ctx.phase, PlaybackPhase.loading);
    tuning.complete(_opened);
    await ctx.settle();

    expect(ctx.phase, PlaybackPhase.playing);
    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(3));
  });

  group('while the server is still busy with a channel that was left', () {
    late HeldTimers timers;
    late TestContext ctx;
    late Completer<Object?> tuning;

    /// Leaves a channel after a while. The server refuses the next one.
    Future<void> leave({required Duration after}) async {
      timers = HeldTimers();
      tuning = Completer();
      ctx = TestContext(playbackInfo: Sequence([tuning, 500, _opened]));
      unawaited(timers.run(() => ctx.sut.start(_channel)));
      await timers.elapse(after);
      unawaited(timers.run(() => ctx.sut.start(_channel)));
      await ctx.settle();
      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(greaterThan(1)));
    }

    test('waits for its tuner, but only until that takes too long', () async {
      await leave(after: const Duration(minutes: 1));
      expect(ctx.phase, PlaybackPhase.loading);

      await timers.elapse(openingLimit - const Duration(minutes: 1));

      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(3));
      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('does not wait for it once it has taken too long', () async {
      await leave(after: openingLimit);

      expect(ctx.phase, PlaybackPhase.failed);
      expect(ctx.sut.state.value.problem, PlaybackProblem.unplayable);
    });
  });

  group('someone else', () {
    /// Goes to a channel while another person's is still opening. The server has one tuner.
    Future<TestContext> takeOver({required String address}) async {
      final streams = OpenStreams();
      final tuning = Completer<Object?>();
      final first = TestContext(playbackInfo: tuning, streams: streams);
      final next = TestContext(playbackInfo: Sequence([500, _opened]), streams: streams, address: address);
      unawaited(first.sut.start(_channel));
      await first.settle();
      await first.sut.stop();

      unawaited(next.sut.start(_channel));
      await next.settle();
      tuning.complete(_opened);
      await next.settle();
      expect(first.server.to('/LiveStreams/Close'), hasLength(1));
      return next;
    }

    test('gets the tuner that the last person left', () async {
      final ctx = await takeOver(address: 'http://server');

      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('does not wait for the tuner of another server', () async {
      final ctx = await takeOver(address: 'http://elsewhere');

      expect(ctx.phase, PlaybackPhase.failed);
    });
  });

  group('OpenStreams', () {
    test('knows when a sign-in has nothing left to give back, however long that takes', () async {
      final server = FakeServer();
      final opening = Completer<void>();
      final sut = OpenStreams()
        ..add(server.client(token: 'a'), opening.future, awaited: Future.value())
        ..add(server.client(token: 'b'), Completer<void>().future);
      await pumpEventQueue();
      expect(sut.awaitedOn(server.client().baseUrl), hasLength(1));
      var isReturned = false;
      unawaited(sut.whenReturned('a').then((_) => isReturned = true));
      await pumpEventQueue();
      expect(isReturned, isFalse);

      opening.completeError(const ServerUnreachable('gone'));
      await pumpEventQueue();

      expect(isReturned, isTrue);
    });
  });

  test('does not ask a second time when nothing else was tuned in', () async {
    final ctx = TestContext(playbackInfo: 500);

    await ctx.sut.start(_channel);

    expect(ctx.phase, PlaybackPhase.failed);
    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
  });
}
