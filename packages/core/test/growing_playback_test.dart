import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'growing_session_test.dart' show FakeRelay;
import 'playback_test.dart' show TestContext, testCapabilities;

const _growing = {
  'PlaySessionId': 'session1',
  'MediaSources': [
    {'Id': 'live1', 'IsInfiniteStream': true, 'TranscodingUrl': '/videos/item1/master.m3u8?ApiKey=token'},
  ],
};

/// Channels and running recordings come with a stand-in instead of a source.
BaseItemDto _newItem(BaseItemKind type, {bool isPlayed = false}) => BaseItemDto({
  'Id': 'item1',
  'Type': type.value,
  'MediaType': 'Video',
  'UserData': {'Played': isPlayed},
  'MediaSources': [
    {'Id': 'item1', 'Type': 'Placeholder'},
  ],
});

final _recording = _newItem(BaseItemKind.recording);
final _channel = _newItem(BaseItemKind.tvChannel);

/// Like the TV.
const _seekingCapabilities = PlaybackCapabilities(
  containers: [],
  video: [VideoSupport(codec: 'h264', maxLevel: 51)],
  audioCodecs: ['aac'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
  canSeekGrowing: true,
);

void main() {
  Duration at(int seconds) => Duration(seconds: seconds);

  /// Has two minutes of video so far.
  TestContext newContext({Object? playbackInfo = _growing, PlaybackCapabilities capabilities = testCapabilities}) =>
      TestContext(
        playbackInfo: playbackInfo,
        relay: FakeRelay()..seconds = List.filled(40, 3),
        capabilities: capabilities,
      );

  /// Jumps, and waits until the player is there.
  Future<void> jump(TestContext ctx, HeldTimers timers, Duration to, {Duration rest = growingSeekRest}) async {
    unawaited(ctx.sut.seekTo(to));
    ctx.now = ctx.now.add(rest);
    await timers.elapse(rest);
  }

  test('starts a running recording at its beginning', () async {
    final ctx = newContext();

    await ctx.sut.start(_recording);
    await ctx.advance(at(2));

    expect((ctx.phase, ctx.sut.position.value, ctx.sut.reach.value), (PlaybackPhase.playing, at(2), at(122)));
    expect(ctx.player.current.uri.host, '127.0.0.1');
    expect((ctx.sut.state.value.isGrowing, ctx.sut.state.value.isLive), (true, false));
  });

  test('nobody asks for the subtitles of a running recording beforehand', () async {
    final ctx = newContext(
      playbackInfo: const {
        'PlaySessionId': 'session1',
        'MediaSources': [
          {
            'Id': 'live1',
            'IsInfiniteStream': true,
            'TranscodingUrl': '/videos/item1/master.m3u8?ApiKey=token',
            'MediaStreams': [
              {'Type': 'Subtitle', 'Index': 2, 'Codec': 'subrip', 'IsTextSubtitleStream': true},
            ],
          },
        ],
      },
    );
    ctx.server.answers['GET /Sessions'] = const <Object>[];
    await ctx.sut.start(_recording);

    await ctx.sut.expectSubtitles();

    expect((ctx.sut.state.value.isGrowing, ctx.sut.state.value.subtitleStreams.length), (true, 1));
    expect(ctx.files.asked, isEmpty);
  });

  test('joins a channel as it is broadcast', () async {
    final ctx = newContext();

    await ctx.sut.start(_channel);

    expect(ctx.player.current.uri.host, 'server');
    expect(ctx.sut.state.value.isLive, isTrue);
  });

  test('tells the player of the picture of a channel, which is known once it is open', () async {
    final ctx = newContext(
      playbackInfo: const {
        'MediaSources': [
          {
            'Id': 'live1',
            'IsInfiniteStream': true,
            'TranscodingUrl': '/videos/item1/master.m3u8?ApiKey=token',
            'MediaStreams': [
              {'Type': 'Video', 'Index': 0, 'AspectRatio': '4:3', 'ReferenceFrameRate': 50},
            ],
          },
        ],
      },
    );

    await ctx.sut.start(_channel);

    expect(ctx.player.picture, (aspectRatio: 4 / 3, frameRate: 50, mayScreenFollow: true));
  });

  test('shows a channel at the normal speed, whatever was chosen for the video before', () async {
    final ctx = newContext();
    await ctx.sut.setSpeed(1.5);

    await ctx.sut.start(_channel);
    await ctx.advance(at(1));

    expect(ctx.player.current.log, isNot(contains(startsWith('speed'))));
    expect(ctx.sut.state.value.speed, 1.5);
  });

  for (final (name, capabilities, last) in [
    ('that is opened again for every jump', testCapabilities, 111),
    ('that can move around by itself', _seekingCapabilities, 108),
  ]) {
    group('with a player $name', () {
      /// Has watched a channel for two seconds, and nothing new has come in since.
      Future<TestContext> tuneIn() async {
        final ctx = newContext(capabilities: capabilities);
        await ctx.sut.start(_channel);
        await ctx.advance(at(1));
        await ctx.advance(at(1));
        return ctx;
      }

      test('shows at once how close to live a jump gets, and stays there', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = await tuneIn();
          await jump(ctx, timers, at(60));
          await ctx.advance(at(1));
          expect(ctx.sut.position.value, at(61));

          unawaited(ctx.sut.seekTo(at(9999)));

          expect(ctx.sut.position.value, at(last));
          ctx.now = ctx.now.add(growingSeekRest);
          await timers.elapse(growingSeekRest);
          await ctx.advance(at(1));
          expect(ctx.sut.position.value, at(last + 1));
          expect(ctx.sut.isAtLive, isTrue);
        });
      });

      test('counts the pieces that must have come since the last look', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = await tuneIn();
          (ctx.relay! as FakeRelay).seconds = List.filled(42, 3);
          await ctx.advance(at(7));

          unawaited(ctx.sut.seekTo(at(9999)));

          expect(ctx.sut.position.value, at(last + 6));
          ctx.now = ctx.now.add(growingSeekRest);
          await timers.elapse(growingSeekRest);
          await ctx.advance(Duration.zero);
          expect(ctx.sut.position.value, at(last + 6));
        });
      });

      test('expects nothing more of a channel that has stopped', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = await tuneIn();
          await ctx.advance(at(11));
          await ctx.advance(at(8));

          unawaited(ctx.sut.seekTo(at(9999)));

          expect(ctx.sut.position.value, at(last));
        });
      });

      test('stays where it is when that is closer to live than a jump gets', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = await tuneIn();
          await ctx.advance(at(1));
          ctx.player.current.position = at(115);
          await ctx.advance(Duration.zero);

          unawaited(ctx.sut.seekTo(at(9999)));

          expect((ctx.sut.position.value, ctx.sut.isSeeking.value), (at(115), false));
          unawaited(ctx.sut.seekTo(at(114)));
          expect(ctx.sut.position.value, at(last));
        });
      });
    });
  }

  test('goes from the beginning of a channel that was just opened to where live really is', () async {
    final ctx = newContext(capabilities: _seekingCapabilities);
    final relay = ctx.relay! as FakeRelay..seconds = [4];
    await ctx.sut.start(_channel);
    await ctx.advance(at(1));
    relay.seconds = [4, 2, 4, 2];
    await ctx.advance(at(7));
    await ctx.sut.seekTo(Duration.zero);
    await ctx.advance(at(1));

    await ctx.sut.catchUp();
    expect(ctx.sut.position.value, at(1), reason: 'There is no more than twelve seconds of it');

    relay.seconds = [4, 2, 4, 2, 4, 2, 4, 2];
    await ctx.advance(at(9));
    await ctx.sut.seekTo(Duration.zero);
    await ctx.sut.catchUp();
    expect(ctx.sut.position.value, greaterThanOrEqualTo(at(6)));
    expect(ctx.player.current.position, ctx.sut.position.value);
  });

  test('gets as close to live as there is by now, also when less of that was certain', () async {
    final ctx = newContext(capabilities: _seekingCapabilities);
    final relay = ctx.relay! as FakeRelay
      ..seconds = [
        for (var i = 0; i < 10; i++) ...const [4, 2],
      ];
    await ctx.sut.start(_channel);
    await ctx.advance(at(1));
    await ctx.sut.seekTo(Duration.zero);
    await ctx.advance(at(6));
    relay.seconds = [...relay.seconds, 4, 2];

    final jump = ctx.sut.catchUp();
    expect(ctx.sut.position.value, at(50));
    await jump;

    expect((ctx.player.current.position, ctx.sut.position.value), (at(54), at(54)));
  });

  test('shows where a jump really ended up when less has come than was due', () async {
    final ctx = newContext(capabilities: _seekingCapabilities);
    await ctx.sut.start(_channel);
    for (final seconds in const [1, 1, 2, 5]) {
      await ctx.advance(at(seconds));
    }

    final jump = ctx.sut.catchUp();
    expect(ctx.sut.position.value, at(114));
    await jump;

    expect((ctx.player.current.position, ctx.sut.position.value), (at(108), at(108)));
  });

  test('goes elsewhere at once while the player does not know the way to live yet', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = newContext(capabilities: _seekingCapabilities);
      await ctx.sut.start(_channel);
      await ctx.advance(at(1));
      await ctx.advance(at(1));
      ctx.player.current.canSeek = false;
      unawaited(ctx.sut.catchUp());
      await pumpEventQueue();
      expect(ctx.sut.isSeeking.value, isTrue);

      unawaited(ctx.sut.seekTo(at(1)));
      ctx.player.current.canSeek = true;
      await timers.elapse(growingSecondTryDelay);

      expect((ctx.sut.isSeeking.value, ctx.player.current.position), (false, at(1)));
      expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 0', 'seek 108', 'seek 1']);
    });
  });

  group('paused before it ever played', () {
    /// Opens [item] and pauses it before it is there.
    Future<TestContext> openPaused(BaseItemDto item, {Duration? to}) async {
      final ctx = newContext(capabilities: _seekingCapabilities);
      ctx.player.holdPrepare = Completer();
      unawaited(ctx.sut.start(item));
      await ctx.settle();
      await ctx.sut.pause();
      if (to != null) {
        await ctx.sut.seekTo(to);
      }
      ctx.player.holdPrepare!.complete();
      await ctx.settle();
      await ctx.advance(at(1));
      await ctx.advance(at(1));
      expect(ctx.phase, PlaybackPhase.paused);
      return ctx;
    }

    Iterable<String> findSeeks(TestContext ctx) => ctx.player.current.log.where((entry) => entry.startsWith('seek'));

    test('shows where a channel will go on, and skips from there', () async {
      final ctx = await openPaused(_channel);

      await ctx.sut.seekTo(at(60));
      expect(ctx.sut.position.value, at(60));

      await ctx.sut.seekBy(at(10));
      expect(ctx.sut.position.value, at(70));
      await ctx.settle();
      expect(ctx.bodies('/Sessions/Playing/Progress').last, containsPair('PositionTicks', at(70).inMicroseconds * 10));

      await ctx.sut.play();
      expect(findSeeks(ctx), ['seek 70']);
    });

    test('shows how close to live it will go on', () async {
      final ctx = await openPaused(_channel);

      await ctx.sut.catchUp();
      expect(ctx.sut.position.value, at(108));

      await ctx.sut.play();
      expect(findSeeks(ctx), ['seek 108']);
    });

    test('shows no place that a recording does not have, for a jump made while it opened', () async {
      final ctx = await openPaused(_recording, to: at(9999));

      expect(ctx.sut.position.value, at(108));
      await ctx.sut.play();
      expect(findSeeks(ctx), ['seek 108']);
    });

    test('skips from where it goes on, also while the player is still on its way there', () async {
      final ctx = await openPaused(_channel);
      await ctx.sut.seekTo(at(60));
      final way = ctx.player.current.holdSeek = Completer();
      final playing = ctx.sut.play();
      await ctx.settle();
      ctx.player.current.position = at(2);

      await ctx.sut.tick();
      expect(ctx.sut.position.value, at(60));

      final jump = ctx.sut.seekBy(at(10));
      way.complete();
      await (playing, jump).wait;
      await ctx.sut.tick();

      expect(findSeeks(ctx), ['seek 60', 'seek 70']);
      expect(ctx.sut.position.value, at(70));
    });

    test('shows where it really is when the player never gets there', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await openPaused(_channel);
        await ctx.sut.seekTo(at(60));
        await ctx.advance(growingNewsSpan);
        ctx.player.current.canSeek = false;
        final playing = ctx.sut.play();
        await ctx.settle();
        await timers.elapse(growingSecondTryDelay);
        await playing;

        ctx.player.current.position = at(2);
        await ctx.sut.tick();

        expect(findSeeks(ctx), ['seek 60', 'seek 60']);
        expect(ctx.sut.position.value, at(2));
      });
    });

    test('shows where a recording will go on in another quality', () async {
      final ctx = newContext(capabilities: _seekingCapabilities);
      await ctx.sut.start(_recording);
      await ctx.advance(at(1));
      await ctx.sut.seekTo(at(41));
      await ctx.sut.pause();
      await ctx.sut.setMaxBitrate(4000000);
      expect((ctx.player.sessions.length, ctx.sut.position.value), (2, at(41)));

      await ctx.sut.seekTo(at(60));
      expect(ctx.sut.position.value, at(60));

      await ctx.sut.play();
      expect(findSeeks(ctx), ['seek 60']);
    });
  });

  test('stays where someone went while the player did not know the start yet', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = newContext(capabilities: _seekingCapabilities);
      ctx.player.holdPrepare = Completer();
      unawaited(ctx.sut.start(_recording, from: at(90)));
      await ctx.settle();
      await ctx.sut.pause();
      ctx.player.holdPrepare!.complete();
      await ctx.settle();
      expect(ctx.phase, PlaybackPhase.paused);
      ctx.player.current.canSeek = false;
      unawaited(ctx.sut.play());
      await ctx.settle();

      ctx.player.current.canSeek = true;
      await ctx.sut.seekTo(at(20));
      await timers.elapse(growingSecondTryDelay);
      await timers.elapse(growingSecondTryDelay);
      await ctx.advance(Duration.zero);

      expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 90', 'seek 20']);
      expect(ctx.sut.position.value, at(20));
    });
  });

  group('once a recording has ended', () {
    for (final from in const [100, 110]) {
      test('gets to its end by skipping past it from $from s', () async {
        final ctx = newContext(capabilities: _seekingCapabilities);
        (ctx.relay! as FakeRelay).isComplete = true;
        await ctx.sut.start(_recording);
        await ctx.advance(at(1));
        await ctx.sut.seekTo(at(from));

        await ctx.sut.seekBy(at(30));

        expect(ctx.player.current.log.last, 'seek 120');
        expect(ctx.sut.position.value, at(120));
      });
    }
  });

  test('says so when a recording starts elsewhere than it should', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = newContext(capabilities: _seekingCapabilities);
      ctx.player
        ..canSeek = false
        ..startsAt = at(108);

      unawaited(ctx.sut.start(_recording));
      await timers.elapse(growingSecondTryDelay);
      await ctx.advance(at(1));

      expect((ctx.phase, ctx.sut.position.value), (PlaybackPhase.playing, at(109)));
      expect(ctx.notices, [PlaybackNotice.startMissed]);
    });
  });

  test('goes nowhere in a recording that has only just begun', () async {
    final ctx = newContext(capabilities: _seekingCapabilities);
    (ctx.relay! as FakeRelay).seconds = List.filled(3, 3);
    await ctx.sut.start(_recording);
    await ctx.advance(at(1));

    await ctx.sut.seekTo(at(8));

    expect((ctx.sut.position.value, ctx.sut.reach.value), (at(1), at(10)));
  });

  group('catchUp', () {
    /// Goes to live while the server is still handing over what it recorded before.
    Future<TestContext> catchUp(HeldTimers timers) async {
      final ctx = newContext();
      final relay = ctx.relay! as FakeRelay;
      await ctx.sut.start(_recording);
      await ctx.advance(at(1));
      unawaited(ctx.sut.catchUp());
      relay.seconds = List.filled(80, 3);
      ctx.now = ctx.now.add(growingSeekRest);
      await timers.elapse(growingSeekRest);
      relay.seconds = List.filled(200, 3);
      await ctx.advance(growingListQuickLifetime);
      await ctx.advance(at(1));
      expect((ctx.sut.isAtLive, ctx.sut.isBehind), (false, false));
      return ctx;
    }

    /// Nothing new, so the server is done.
    Future<void> settle(TestContext ctx, HeldTimers timers) async {
      await ctx.advance(growingListQuickLifetime);
      await ctx.advance(at(1));
      ctx.now = ctx.now.add(growingSeekRest);
      await timers.elapse(growingSeekRest);
      await ctx.advance(at(1));
    }

    test('goes on to live once everything recorded before is there', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await catchUp(timers);

        await settle(ctx, timers);

        expect(ctx.sut.isAtLive, isTrue);
        expect(ctx.sut.position.value, greaterThan(at(580)));
      });
    });

    test('leaves someone alone who went elsewhere meanwhile', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = await catchUp(timers);
        await jump(ctx, timers, at(30));

        await settle(ctx, timers);

        expect(ctx.sut.position.value, lessThan(at(60)));
      });
    });

    for (final (who, stop) in <(String, Future<void> Function(TestContext ctx))>[
      ('someone alone who paused meanwhile', (ctx) => ctx.sut.pause()),
      ('it where the device paused it meanwhile', (ctx) async => ctx.player.current.emit(const PlayerInterrupted())),
    ]) {
      test('leaves $who', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final ctx = await catchUp(timers);
          await stop(ctx);
          final place = ctx.sut.position.value;

          await settle(ctx, timers);
          await ctx.sut.play();
          await settle(ctx, timers);

          expect(ctx.sut.position.value, lessThan(place + at(30)));
        });
      });
    }
  });

  test('opens the player once for several quick jumps', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = newContext();
      await ctx.sut.start(_recording);
      await ctx.advance(at(1));

      for (var i = 0; i < 5; i++) {
        await jump(ctx, timers, ctx.sut.position.value + at(10), rest: growingSeekRest ~/ 2);
      }
      expect(ctx.player.sessions, hasLength(1));
      ctx.now = ctx.now.add(growingSeekRest);
      await timers.elapse(growingSeekRest);
      await ctx.advance(Duration.zero);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.sut.position.value, at(51));
    });
  });

  test('does not take the rest before a jump for a player that is stuck, however long the pause was', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = newContext();
      await ctx.sut.start(_recording);
      await ctx.sut.pause();
      await ctx.advance(const Duration(minutes: 5), isMoving: false);

      unawaited(ctx.sut.seekTo(at(60)));
      await ctx.advance(growingSeekRest ~/ 2, isMoving: false);

      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
      expect(ctx.phase, PlaybackPhase.paused);
    });
  });

  test('goes where someone moved while a recording was opened again', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final ctx = newContext();
      await ctx.sut.start(_recording);
      await ctx.advance(at(1));
      ctx.player.holdPrepare = Completer();
      unawaited(ctx.sut.setMaxBitrate(4000000));
      await ctx.settle();

      await ctx.sut.seekTo(at(60));
      ctx.player.holdPrepare!.complete();
      await ctx.settle();
      ctx.now = ctx.now.add(growingSeekRest);
      await timers.elapse(growingSeekRest);
      await ctx.advance(Duration.zero);

      expect(ctx.sut.position.value, at(60));
    });
  });

  test('cannot move in a channel before there is any of it', () async {
    final ctx = newContext()..player.holdPrepare = Completer();
    unawaited(ctx.sut.start(_channel));
    await ctx.settle();

    await ctx.sut.seekTo(at(30));

    expect(ctx.sut.position.value, Duration.zero);
  });

  for (final (name, item, expected) in [
    ('keeps its place in a recording', _recording, 60),
    ('is live again on a channel', _channel, 0),
  ]) {
    test('$name after a change of quality', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = newContext();
        await ctx.sut.start(item);
        await ctx.advance(at(1));
        await ctx.advance(at(1));
        await jump(ctx, timers, at(60));

        await ctx.sut.setMaxBitrate(4000000);
        await ctx.advance(Duration.zero);

        expect(ctx.sut.position.value, at(expected));
      });
    });
  }

  for (final (container, path) in [('mkv', '/Videos/item1/stream.mkv'), ('ts', '/videos/item1/master.m3u8')]) {
    test('plays a recording that ended meanwhile like any video, in $container', () async {
      final ctx = newContext(
        playbackInfo: {
          'MediaSources': [
            {
              'Id': 'done',
              'RunTimeTicks': at(300).inTicks,
              'SupportsDirectPlay': true,
              'Container': container,
              'TranscodingUrl': '/videos/item1/master.m3u8',
              'MediaStreams': [
                {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'BitRate': 8000000},
              ],
            },
          ],
        },
      );

      await ctx.sut.start(_recording, from: at(60));

      expect(ctx.player.sessions.single.uri.path, path);
      expect(ctx.player.current.log, contains('seek 60'));
      expect((ctx.sut.state.value.isGrowing, ctx.sut.state.value.duration), (false, at(300)));
    });
  }

  group('where the video ends for now', () {
    test('waits for more instead of lowering the quality', () async {
      final ctx = newContext();
      await ctx.sut.start(_channel);
      await ctx.advance(at(111));

      await ctx.advance(stallLimit, isMoving: false);

      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.notices, isEmpty);
    });

    test('opens it again when nothing comes', () async {
      final ctx = newContext();
      await ctx.sut.start(_channel);
      await ctx.advance(at(120));

      await ctx.advance(growingStallLimit, isMoving: false);

      expect(ctx.player.sessions, hasLength(2));
    });
  });

  for (final (name, item) in [('a channel', _channel), ('a recording', _recording)]) {
    test('lowers the quality of $name that stands still, also where a film would follow the line', () async {
      final ctx = newContext();
      await ctx.sut.start(item, measuredBitrate: 20000000, automaticBitrate: qualitySteps.first);
      await ctx.advance(at(20));

      await ctx.advance(stallLimit, isMoving: false);

      expect(ctx.notices, [PlaybackNotice.qualityLowered]);
      expect(ctx.bodies('/Items/item1/PlaybackInfo').map((body) => body['MaxStreamingBitrate']), [20000000, 15000000]);
    });
  }

  test('begins on another mobile network as if nothing was known, because nothing shows what that carries', () async {
    const limit = (chosen: null, measured: costlyBitrate, automatic: mostCostlyBitrate, custom: null);
    final ctx = newContext();
    await ctx.sut.start(_channel, measuredBitrate: limit.measured, automaticBitrate: limit.automatic);
    await ctx.advance(at(20));
    await ctx.advance(stallLimit, isMoving: false);

    await ctx.sut.adaptTo(limit);

    expect(ctx.bodies('/Items/item1/PlaybackInfo').map((body) => body['MaxStreamingBitrate']), [
      costlyBitrate,
      1500000,
      costlyBitrate,
    ]);
  });

  test('opens a recording that stands still far from its end again, however slowly it comes in', () async {
    final ctx = newContext();
    await ctx.sut.start(_recording, maxBitrate: qualitySteps.last);
    await ctx.advance(at(20));

    for (var second = 0; second < stallLimit.inSeconds; second++) {
      expect(ctx.player.sessions, hasLength(1));
      ctx.player.current.arrival = Arrival(received: second * qualitySteps.last ~/ 10);
      await ctx.advance(at(1), isMoving: false);
    }

    expect(ctx.player.sessions, hasLength(2));
    expect(ctx.notices, isEmpty);
  });

  test(
    'leaves the quality of a recording alone when it stops now and then, because it never comes in faster',
    () async {
      final ctx = newContext();
      await ctx.sut.start(_recording);

      for (var time = 0; time < mostDroughts + 1; time++) {
        await ctx.advance(at(20));
        for (var second = 0; second < 6; second++) {
          final received = ctx.player.current.arrival.received ?? 0;
          ctx.player.current.arrival = Arrival(received: received + 500000);
          await ctx.advance(at(1), isMoving: false);
        }
        await ctx.advance(at(1));
      }

      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.notices, isEmpty);
    },
  );

  group('left early', () {
    for (final (name, isPlayedBefore, isPlayedAfter, hasEnded, isUndone) in [
      ('is not watched, whatever the server thinks', false, true, false, true),
      ('needs nothing when the server knows better', false, false, false, false),
      ('stays watched when it was before', true, true, false, false),
      ('counts when it was seen to its end', false, true, true, false),
    ]) {
      test(name, () async {
        final ctx = newContext();
        ctx.server.answers.addAll({
          'GET /Items/item1': _newItem(BaseItemKind.recording, isPlayed: isPlayedAfter).json,
          'DELETE /UserPlayedItems/item1': <String, Object?>{},
        });
        await ctx.sut.start(_newItem(BaseItemKind.recording, isPlayed: isPlayedBefore));

        if (hasEnded) {
          (ctx.relay! as FakeRelay).isComplete = true;
          ctx.player.current.emit(const PlayerEnded());
          await ctx.settle();
          expect(ctx.phase, PlaybackPhase.ended);
        } else {
          await ctx.sut.stop();
        }
        await ctx.settle();

        expect(ctx.server.to('/UserPlayedItems/item1'), hasLength(isUndone ? 1 : 0));
      });
    }

    for (final (name, seconds, isUndone) in [
      ('is not watched either once the recording is over', 60, true),
      ('counts when only the credits of a finished recording are left', 110, false),
    ]) {
      test(name, () async {
        final ctx = newContext();
        ctx.server.answers.addAll({
          'GET /Items/item1': _newItem(BaseItemKind.recording, isPlayed: true).json,
          'DELETE /UserPlayedItems/item1': <String, Object?>{},
        });
        await ctx.sut.start(_recording);
        await ctx.advance(at(seconds));

        (ctx.relay! as FakeRelay).isComplete = true;
        await ctx.advance(growingListLifetime, isMoving: false);
        await ctx.sut.stop();
        await ctx.settle();

        expect(ctx.server.to('/UserPlayedItems/item1'), hasLength(isUndone ? 1 : 0));
      });
    }

    test('is not what happens when something else follows its end at once', () async {
      final ctx = newContext();
      ctx.server.answers['GET /Items/item1'] = _newItem(BaseItemKind.recording, isPlayed: true).json;
      ctx.sut.state.listen((state) => state.phase == PlaybackPhase.ended ? unawaited(ctx.sut.stop()) : null);
      await ctx.sut.start(_recording);

      (ctx.relay! as FakeRelay).isComplete = true;
      ctx.player.current.emit(const PlayerEnded());
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.stopped);
      expect(ctx.server.to('/UserPlayedItems/item1'), isEmpty);
    });
  });

  group('on a device that cannot go back', () {
    test('stays at what is broadcast', () async {
      final ctx = TestContext(playbackInfo: _growing);
      await ctx.sut.start(_channel);

      await ctx.sut.seekTo(at(10));

      expect((ctx.sut.canSeek, ctx.player.sessions.length), (false, 1));
    });

    test('knows from the clock how far behind it is', () async {
      final ctx = TestContext(playbackInfo: _growing);
      await ctx.sut.start(_channel);
      await ctx.advance(at(10));

      await ctx.sut.pause();
      await ctx.advance(at(300), isMoving: false);

      expect((ctx.sut.position.value, ctx.sut.reach.value), (at(10), at(310)));
    });
  });
}
