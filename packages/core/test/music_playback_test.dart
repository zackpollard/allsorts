import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show FakePlayer, testCapabilities;

const _length = Duration(minutes: 3);

Map<String, Object?> newSong(int number, {Duration? length = _length, Map<String, Object?> extra = const {}}) => {
  'Id': 's$number',
  'Name': 'Song $number',
  'Type': 'Audio',
  'MediaType': 'Audio',
  'RunTimeTicks': ?length?.inTicks,
  'MediaSources': [
    {
      'Id': 's$number',
      'Protocol': 'File',
      'Container': 'flac',
      'RunTimeTicks': ?length?.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': <Object>[],
    },
  ],
  ...extra,
};

/// The one player with music on it.
class MusicContext {
  MusicContext({int songs = 4, this.isGapless = false}) {
    for (var number = 1; number <= songs; number++) {
      addSong(newSong(number));
    }
  }

  final bool isGapless;
  final server = FakeServer({
    'POST /Sessions/Playing': 204,
    'POST /Sessions/Playing/Progress': 204,
    'POST /Sessions/Playing/Stopped': 204,
  });
  final device = FakePlayer();
  final logger = MemoryLogger();
  final preferences = DevicePreferences(MemoryStore());
  final person = PersonPreferences(MemoryStore(), 'p');
  final songs = <BaseItemDto>[];
  var now = DateTime(2026);
  late final client = server.client();
  late final library = Library(client: client, logger: logger);
  late final queue = PlayQueue();
  late final profile = Profile(client: client, logger: logger);
  late final player = QueuePlayer(
    queue: queue,
    library: library,
    extras: VideoExtras(client: client, logger: logger),
    profile: profile,
    connection: Connection(client: client, device: preferences, logger: logger, now: () => now),
    device: preferences,
    person: person,
    logger: logger,
    now: () => now,
    playback: Playback(
      client: client,
      player: device,
      planner: PlaybackPlanner(
        client: client,
        findCapabilities: () => isGapless ? _gaplessCapabilities : testCapabilities,
      ),
      reporter: PlaybackReporter(client: client, logger: logger, queue: queue),
      files: FakeFiles(const {}),
      logger: logger,
      now: () => now,
    ),
  );

  late final music = MusicPlayer(
    player: player,
    music: Music(client: client, library: library, logger: logger, store: MemoryStore(), accountId: 'p'),
    library: library,
    events: const Stream.empty(),
    logger: logger,
  );

  void addSong(Map<String, Object?> song) {
    final id = song['Id'];
    server.answers['GET /Items/$id'] = song;
    server.answers['POST /Items/$id/PlaybackInfo'] = {'PlaySessionId': id, 'MediaSources': song['MediaSources']};
    songs.add(BaseItemDto(song));
  }

  String? get playing => player.state.value.item?.id;

  List<String?> get queued => [for (final entry in queue.state.value.entries) entry.item.id];

  /// For someone who looks at its page.
  void addFilm() {
    final sources = [
      {
        'Id': 'film',
        'Protocol': 'File',
        'Container': 'mp4',
        'SupportsDirectPlay': true,
        'MediaStreams': [
          {'Index': 0, 'Type': 'Video', 'Codec': 'h264'},
        ],
      },
    ];
    server.answers['GET /Items/film'] = {'Id': 'film', 'Type': 'Movie', 'MediaSources': sources};
    server.answers['POST /Items/film/PlaybackInfo'] = {'PlaySessionId': 'film', 'MediaSources': sources};
  }

  Future<void> goTo(Duration position) async {
    device.current.position = position;
    await player.tick();
    await pumpEventQueue();
    await player.tick();
    await pumpEventQueue();
  }

  Future<void> finishSong() async {
    now = now.add(_length);
    device.current.position = _length;
    await player.tick();
    device.current.emit(const PlayerEnded());
    await pumpEventQueue();
  }
}

const _gaplessCapabilities = PlaybackCapabilities(
  containers: ['mp4'],
  video: [VideoSupport(codec: 'h264')],
  audioCodecs: ['aac'],
  segmentFormat: SegmentFormat.fmp4,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
  isGapless: true,
);

class _Director extends Fake implements PlaybackDirector {}

void main() {
  group('a player that goes on without a gap', () {
    late MusicContext ctx;
    setUp(() async {
      ctx = MusicContext(isGapless: true);
      await ctx.player.playAll(ctx.songs);
    });

    List<String?> expected() => [for (final song in ctx.device.expected) song?.uri.pathSegments[1]];

    test('hears which song is next shortly before the end, and gets it at the same address', () async {
      await ctx.goTo(_length - const Duration(seconds: 16));
      expect(expected(), isEmpty);

      await ctx.goTo(_length - const Duration(seconds: 14));
      expect(expected(), ['s2']);
      ctx.addFilm();
      await ctx.player.prepare(BaseItemDto(const {'Id': 'film'}));
      await ctx.finishSong();

      expect(ctx.device.sessions.map((session) => session.uri).last, ctx.device.expected.single!.uri);
      expect(ctx.server.to('/Items/s2/PlaybackInfo'), hasLength(1));
      expect(ctx.server.to('/Items/film/PlaybackInfo'), hasLength(1));
    });

    test('hears how loud that song will be', () async {
      ctx
        ..addSong(newSong(2, extra: {'NormalizationGain': -6}))
        ..player.setLevel(50);

      await ctx.goTo(_length);

      expect(ctx.device.expected.single!.volume, closeTo(0.25, 0.01));
    });

    test('hears of another one when the queue changes', () async {
      await ctx.goTo(_length - const Duration(seconds: 10));

      ctx.queue.remove(ctx.queue.state.value.next!.id);
      await ctx.goTo(_length - const Duration(seconds: 9));

      expect(expected(), ['s2', null, 's3']);
    });

    test('forgets a song that is taken out, also when nobody knows about the one after it', () async {
      ctx.server.answers['GET /Items/s3'] = const ServerUnreachable('gone');
      await ctx.goTo(_length - const Duration(seconds: 10));

      ctx.queue.remove(ctx.queue.state.value.next!.id);
      await ctx.goTo(_length - const Duration(seconds: 9));

      expect(expected(), ['s2', null]);
    });

    test('hears of the same song again when it will be louder', () async {
      ctx
        ..addSong(newSong(2, extra: {'NormalizationGain': -6}))
        ..player.toggleMute();
      await ctx.goTo(_length - const Duration(seconds: 10));

      ctx.player.toggleMute();
      await ctx.goTo(_length - const Duration(seconds: 9));
      ctx.person.loudness.value = Loudness.off;
      await ctx.goTo(_length - const Duration(seconds: 8));

      expect(expected(), ['s2', 's2', 's2']);
      expect(ctx.device.expected.map((song) => song!.volume), [0, closeTo(0.5, 0.01), 1]);
      expect(ctx.server.to('/Items/s2/PlaybackInfo'), hasLength(1));
    });

    test('is told how loud a song is that goes on by itself, also at full volume', () async {
      await ctx.goTo(_length - const Duration(seconds: 10));

      await ctx.finishSong();

      expect(ctx.device.current.log, ['prepare', 'volume 1.00', 'play']);
    });

    test('is told to pause when someone paused before the next song was open', () async {
      await ctx.goTo(_length - const Duration(seconds: 10));
      ctx.device.onOpen = (_) => ctx.player.togglePause();

      await ctx.finishSong();

      expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
      expect(ctx.device.current.log.last, 'pause');
      expect(ctx.device.current.log, isNot(contains('play')));
    });

    test('is silent at once when someone pauses while the server is still asked about the next song', () async {
      await ctx.goTo(_length - const Duration(seconds: 10));
      final song = ctx.server.answers['GET /Items/s2'];
      final answer = Completer<Object?>();
      ctx.server.answers['GET /Items/s2'] = answer;

      await ctx.finishSong();
      await ctx.player.togglePause();

      expect(ctx.device.sessions, hasLength(1));
      expect(expected(), ['s2', null]);
      answer.complete(song);
      await pumpEventQueue();
      expect(ctx.device.current.log, isNot(contains('play')));
    });

    test('hears that nothing follows any more once it is to stop after this song', () async {
      await ctx.goTo(_length - const Duration(seconds: 10));

      ctx.player.sleep.stopAfterThis();
      await ctx.goTo(_length - const Duration(seconds: 9));

      expect(expected(), ['s2', null]);
    });

    test('hears nothing of a song that the server has to convert', () async {
      ctx.server.answers['POST /Items/s2/PlaybackInfo'] = {
        'PlaySessionId': 's2',
        'MediaSources': [
          {'Id': 's2', 'Protocol': 'File', 'TranscodingUrl': '/audio/s2/universal.m3u8'},
        ],
      };

      await ctx.goTo(_length - const Duration(seconds: 10));

      expect(ctx.device.expected.whereType<NextSong>(), isEmpty);
    });

    test('hears that nothing follows once a song is longer than the server said', () async {
      await ctx.goTo(_length);

      await ctx.goTo(_length + const Duration(seconds: 16));

      expect(expected(), ['s2', null]);
    });

    test('hears nothing while a group decides what comes next', () async {
      ctx.player.director = _Director();

      await ctx.goTo(_length - const Duration(seconds: 10));

      expect(expected(), isEmpty);
    });
  });

  test('a player that goes on without a gap hears nothing during a song of unknown length', () async {
    final ctx = MusicContext(songs: 0, isGapless: true)
      ..addSong(newSong(1, length: null))
      ..addSong(newSong(2));
    await ctx.player.playAll(ctx.songs);

    await ctx.goTo(const Duration(seconds: 1));

    expect(ctx.device.expected, isEmpty);
  });

  test('a player that cannot go on without a gap is told nothing, and the server not asked', () async {
    final ctx = MusicContext();
    await ctx.player.playAll(ctx.songs);

    await ctx.goTo(_length - const Duration(seconds: 10));

    expect(ctx.device.expected, isEmpty);
    expect(ctx.server.to('/Items/s2/PlaybackInfo'), isEmpty);
  });

  group('loudness', () {
    test('is set before the first sound, and again for the next song', () async {
      final ctx = MusicContext(songs: 0)
        ..addSong(newSong(1, extra: {'NormalizationGain': -6}))
        ..addSong(newSong(2));

      await ctx.player.playAll(ctx.songs);
      expect(ctx.device.current.log.sublist(0, 3), ['prepare', 'volume 0.50', 'play']);
      await ctx.finishSong();

      expect(ctx.device.current.log, isNot(contains(startsWith('volume'))));
    });

    test('changes at once with the setting', () async {
      final ctx = MusicContext(songs: 0)..addSong(newSong(1, extra: {'NormalizationGain': -6}));
      await ctx.player.playAll(ctx.songs);

      ctx.person.loudness.value = Loudness.off;
      await pumpEventQueue();

      expect(ctx.device.current.log.last, 'volume 1.00');
    });
  });

  test('music has a quality of its own', () async {
    final ctx = MusicContext();
    ctx.preferences
      ..quality.value = const Quality.upTo(8000000)
      ..musicQuality.value = const Quality.upTo(320000);

    await ctx.player.playAll(ctx.songs);

    expect(ctx.player.playback.state.value.maxBitrate, 320000);
    ctx.preferences.musicQuality.value = const Quality.upTo(128000);
    await pumpEventQueue();

    expect(ctx.player.playback.state.value.maxBitrate, 128000);
  });

  test('a quality chosen from a phone during a song is the one for music', () async {
    final ctx = MusicContext();
    await ctx.player.playAll(ctx.songs);

    await ctx.player.setQuality(const Quality.upTo(320000));
    await pumpEventQueue();

    expect(
      (ctx.preferences.quality.value, ctx.preferences.musicQuality.value),
      (Quality.best, const Quality.upTo(320000)),
    );
    expect(ctx.player.playback.state.value.maxBitrate, 320000);
  });

  group('someone for whom the server converts no sound', () {
    late MusicContext ctx;
    setUp(() async {
      ctx = MusicContext()
        ..server.answers['GET /Users/Me'] = {
          'Id': 'u1',
          'Policy': UserPolicy.of(enableAudioPlaybackTranscoding: false).json,
        }
        ..preferences.musicQuality.value = const Quality.upTo(192000);
      await ctx.profile.load();
    });

    List<Object?> asked() => [
      for (final request in ctx.server.to('/Items/s1/PlaybackInfo'))
        (request.body! as Map<String, Object?>)['MaxStreamingBitrate'],
    ];

    test('gets songs as they are, whatever someone else chose on this device', () async {
      await ctx.player.playAll(ctx.songs);

      expect(asked(), [qualitySteps.first]);
    });

    test('is not disturbed when the choice changes', () async {
      await ctx.player.playAll(ctx.songs);

      ctx.preferences.musicQuality.value = const Quality.upTo(128000);
      await pumpEventQueue();

      expect(asked(), [qualitySteps.first]);
    });
  });

  group('a song that cannot be played', () {
    test('is passed over', () async {
      final ctx = MusicContext();
      ctx.server.answers['POST /Items/s1/PlaybackInfo'] = {'MediaSources': <Object>[], 'ErrorCode': 'NotAllowed'};

      await ctx.player.playAll(ctx.songs);
      await pumpEventQueue();

      expect(ctx.playing, 's2');
      expect(ctx.player.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('is passed over when it is gone from the server', () async {
      final ctx = MusicContext();
      ctx.server.answers['GET /Items/s1'] = 404;

      await ctx.player.playAll(ctx.songs);
      await pumpEventQueue();

      expect(ctx.playing, 's2');
    });

    test('ends the music when there are several in a row', () async {
      final ctx = MusicContext(songs: 6);
      for (var number = 1; number <= 6; number++) {
        ctx.server.answers['GET /Items/s$number'] = 404;
      }

      await ctx.player.playAll(ctx.songs);
      await pumpEventQueue();

      expect((ctx.playing, ctx.player.state.value.phase), ('s$brokenSongLimit', QueuePhase.failed));
    });

    for (final (reason, answer) in [('out of reach', const ServerUnreachable('')), ('still starting', 503)]) {
      test('is waited for when the server is only $reason', () async {
        final ctx = MusicContext();
        ctx.server.answers['GET /Items/s1'] = answer;

        await ctx.player.playAll(ctx.songs);
        await pumpEventQueue();

        expect((ctx.playing, ctx.player.state.value.phase), ('s1', QueuePhase.failed));
      });
    }

    test('is not passed over when there is no player for the next one either', () async {
      final ctx = MusicContext();
      ctx.device.isMissing = true;

      await ctx.player.playAll(ctx.songs);
      await pumpEventQueue();

      expect((ctx.playing, ctx.player.playback.state.value.problem), ('s1', PlaybackProblem.noPlayer));
    });

    test('is waited for when the server restarts just before it', () async {
      final ctx = MusicContext();
      ctx.server.answers['POST /Items/s1/PlaybackInfo'] = 503;

      await ctx.player.playAll(ctx.songs);
      await pumpEventQueue();

      expect((ctx.playing, ctx.player.playback.state.value.problem), ('s1', PlaybackProblem.serverUnreachable));
    });

    test('is not passed over when it is a film', () async {
      final ctx = MusicContext(songs: 0)
        ..addSong(newSong(1, extra: {'Type': 'Movie', 'MediaType': 'Video'}))
        ..addSong(newSong(2));
      ctx.server.answers['GET /Items/s1'] = 404;

      await ctx.player.playAll(ctx.songs);
      await pumpEventQueue();

      expect(ctx.playing, 's1');
    });
  });

  group('out of sight', () {
    Future<MusicContext> hide(
      Duration away, {
      Future<void> Function(MusicContext ctx)? before,
      List<Map<String, Object?>> items = const [],
    }) async {
      final ctx = MusicContext(songs: items.isEmpty ? 4 : 0);
      items.forEach(ctx.addSong);
      await ctx.player.playAll(ctx.songs);
      ctx.device.current.position = const Duration(minutes: 1);
      await ctx.player.tick();
      await before?.call(ctx);

      // The TV says so twice.
      await ctx.player.suspend();
      await ctx.player.suspend();
      expect(ctx.device.sessions.single.isClosed, isTrue);
      ctx.now = ctx.now.add(away);
      ctx.player.resume();
      await pumpEventQueue();
      return ctx;
    }

    test('music carries on where it was when the app is back soon', () async {
      final ctx = await hide(const Duration(minutes: 2));

      expect(ctx.player.playback.state.value.phase, PlaybackPhase.playing);
      expect(ctx.device.current.log, contains('seek 60'));
    });

    test('music stays silent when the app is back the next morning', () async {
      final ctx = await hide(const Duration(hours: 9));

      expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
      expect(ctx.device.sessions, hasLength(1));
    });

    for (final (away, phase) in [
      (const Duration(minutes: 2), PlaybackPhase.playing),
      (const Duration(hours: 9), PlaybackPhase.paused),
    ]) {
      test('a song that was still loading is ${phase.name} after ${away.inMinutes} minutes', () async {
        final ctx = MusicContext();
        final item = ctx.server.answers['GET /Items/s1'];
        final hold = ctx.server.answers['GET /Items/s1'] = Completer<Object?>();
        final starting = ctx.player.playAll(ctx.songs);
        await pumpEventQueue();

        await ctx.player.suspend();
        hold.complete(item);
        await pumpEventQueue();
        expect(ctx.device.sessions, isEmpty);
        ctx.now = ctx.now.add(away);
        ctx.player.resume();
        await starting;

        expect(ctx.player.playback.state.value.phase, phase);
      });
    }

    for (final request in ['GET /Items/s1', 'POST /Items/s1/PlaybackInfo']) {
      test('a song that was paused before $request was answered stays paused', () async {
        final ctx = MusicContext();
        final answer = ctx.server.answers[request];
        final hold = ctx.server.answers[request] = Completer<Object?>();
        final starting = ctx.player.playAll(ctx.songs);
        await pumpEventQueue();
        await ctx.player.pause();

        await ctx.player.suspend();
        hold.complete(answer);
        await pumpEventQueue();
        ctx.now = ctx.now.add(const Duration(minutes: 2));
        ctx.player.resume();
        await starting;
        await pumpEventQueue();

        expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
      });
    }

    test('music that was paused stays paused', () async {
      final ctx = await hide(const Duration(minutes: 2), before: (ctx) => ctx.player.pause());

      expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
    });

    group('after the device took the sound away', () {
      Future<void> call(MusicContext ctx) async => ctx.device.current.emit(const PlayerInterrupted(isBrief: true));

      test('for a call, music carries on when the app is back soon', () async {
        final ctx = await hide(const Duration(minutes: 2), before: call);

        expect(ctx.player.playback.state.value.phase, PlaybackPhase.playing);
        expect(ctx.device.current.log, contains('seek 60'));
      });

      test('for a call that still goes on by then, it waits for the end of that', () async {
        final ctx = await hide(const Duration(minutes: 2), before: call);

        ctx.device.current.emit(const PlayerInterrupted(isBrief: true));
        expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
        ctx.device.current.emit(const PlayerReleased());

        expect(ctx.player.playback.state.value.phase, PlaybackPhase.playing);
      });

      for (final (what, away, before, item) in <(String, Duration, Future<void> Function(MusicContext), String)>[
        ('for a call long ago', const Duration(hours: 9), call, 'Audio'),
        (
          'for good, as when headphones are pulled out',
          const Duration(minutes: 2),
          (ctx) async => ctx.device.current.emit(const PlayerInterrupted()),
          'Audio',
        ),
        (
          'for good after a call',
          const Duration(minutes: 2),
          (ctx) async {
            await call(ctx);
            ctx.device.current.emit(const PlayerInterrupted());
          },
          'Audio',
        ),
        (
          'for a call in which someone pressed pause',
          const Duration(minutes: 2),
          (ctx) async {
            await call(ctx);
            await ctx.player.pause();
          },
          'Audio',
        ),
        ('from a film', const Duration(minutes: 2), call, 'Video'),
      ]) {
        test('$what, it waits for someone', () async {
          final ctx = await hide(
            away,
            before: before,
            items: [
              newSong(1, extra: {'MediaType': item, 'Type': item == 'Video' ? 'Movie' : 'Audio'}),
            ],
          );

          expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
          expect(ctx.device.sessions, hasLength(1));
        });
      }
    });
  });

  group('files of an audiobook', () {
    MusicContext newContext() {
      Map<String, Object?> file(int number, {Duration at = Duration.zero}) => newSong(
        number,
        extra: {
          'Type': 'AudioBook',
          'UserData': {'PlaybackPositionTicks': at.inTicks},
        },
      );
      return MusicContext(songs: 0)
        ..addSong(file(1))
        ..addSong(file(2, at: const Duration(minutes: 1)));
    }

    test('go on where each was left', () async {
      final ctx = newContext();
      await ctx.player.playAll(ctx.songs);

      await ctx.finishSong();

      expect(ctx.playing, 's2');
      expect(ctx.device.current.log, contains('seek 60'));
    });

    test('keep their place when the one that plays is chosen once more', () async {
      final ctx = newContext();
      await ctx.player.playAll(ctx.songs, start: 1);

      await ctx.player.goTo(ctx.queue.state.value.current);

      expect(ctx.device.current.log, contains('seek 60'));
    });

    test('start over when they repeat', () async {
      final ctx = newContext();
      await ctx.player.playAll(ctx.songs, start: 1);
      ctx.queue.setRepeat(RepeatMode.repeatOne);

      await ctx.finishSong();

      expect(ctx.playing, 's2');
      expect(ctx.device.current.log, isNot(contains(startsWith('seek'))));
    });
  });

  test('a player nobody needs any more does not listen to the settings of the device', () async {
    final ctx = MusicContext();
    final before = ctx.preferences.musicQuality.listenerCount;

    await ctx.player.playAll(ctx.songs);
    await ctx.player.close();

    expect(ctx.preferences.musicQuality.listenerCount, before);
  });

  test('keepCurrent leaves only the song playing, also after shuffling ends', () async {
    final ctx = MusicContext();
    await ctx.player.playAll(ctx.songs, start: 2, isShuffled: true);

    ctx.queue.keepCurrent();
    ctx.queue.setOrder(PlaybackOrder.defaultValue);

    expect(ctx.queued, ['s3']);
  });
}
