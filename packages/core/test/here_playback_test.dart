import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_home.dart';
import 'fakes.dart';
import 'playback_test.dart' show FakePlayer;

/// The app with a player, for someone with a film here.
class _App {
  _App(this.ctx);

  final DownloadsContext ctx;
  final device = FakePlayer();
  final preferences = DevicePreferences(MemoryStore());
  late final here = ctx.of();
  late final HereClient client = ctx.clientOf();
  late final library = Library(client: client, logger: ctx.logger);
  late final queue = PlayQueue();
  late final player = QueuePlayer(
    queue: queue,
    library: library,
    extras: VideoExtras(client: client, logger: ctx.logger),
    profile: Profile(client: client, logger: ctx.logger),
    connection: Connection(client: client, device: preferences, logger: ctx.logger, now: ctx.now),
    device: preferences,
    person: PersonPreferences(MemoryStore(), 'p'),
    logger: ctx.logger,
    now: ctx.now,
    playback: Playback(
      client: client,
      player: device,
      planner: PlaybackPlanner(client: client, findCapabilities: () => ctx.capabilities, here: here, now: ctx.now),
      reporter: PlaybackReporter(client: client, logger: ctx.logger, queue: queue),
      files: HereFiles(files: FakeFiles(const {}), here: here, downloads: ctx.downloads),
      logger: ctx.logger,
      now: ctx.now,
    ),
  );

  Future<void> play(String id, {TrackChoice tracks = const TrackChoice()}) => ctx.run(() async {
    await player.playAll([BaseItemDto(ctx.home.items[id]!)], tracks: tracks);
  });

  Future<void> goTo(Duration position) async {
    device.current.position = position;
    await ctx.run(player.tick);
  }

  Uri get uri => device.current.uri;
}

void main() {
  late DownloadsContext ctx;
  late FakeHome home;
  late _App sut;
  final fileUri = Uri.parse('file:///kept/srv-film.mkv');

  setUp(() async {
    ctx = await DownloadsContext.start();
    home = ctx.home..add({'Id': 'film', 'Type': 'Movie'}, bytes: 100);
    home.add({'Id': 'other', 'Type': 'Movie'}, bytes: 100);
    await ctx.open();
    await ctx.take('film');
    home.requests.clear();
    sut = _App(ctx);
  });

  test('a film that is here plays from here, also with the server in reach', () async {
    await sut.play('film');
    expect(sut.uri, fileUri);
    expect(sut.device.current.log, contains('play'));
    expect(sut.player.playback.state.value.method, PlayMethod.directPlay);
    expect(home.requests.where((request) => request.contains('PlaybackInfo')), isEmpty);
    expect(home.requests, contains('POST /Sessions/Playing'));
  });

  test('a film that is not here comes from the server', () async {
    await sut.play('other');
    expect(sut.uri.host, 'home');
    expect(sut.player.playback.isHere('other'), isFalse);
  });

  test('nobody measures the line for a film that is here', () async {
    home.isAtHome = false;
    await sut.play('film');
    expect(home.requests.where((request) => request.contains('BitrateTest') || request.contains('Endpoint')), isEmpty);
    await sut.play('other');
    expect(home.requests.where((request) => request.contains('BitrateTest')), isNotEmpty);
  });

  test('without the server it plays all the same, and the place is told later', () async {
    home.isAway = true;
    await ctx.run(sut.client.look);
    await sut.play('film');
    expect(sut.uri, fileUri);
    expect(sut.player.state.value.failure, isNull);
    await sut.goTo(const Duration(minutes: 20));
    await ctx.run(sut.player.stop);
    expect(sut.here.find('film')?.resumePosition, const Duration(minutes: 20));

    await sut.play('film');
    home.isAway = false;
    await ctx.run(sut.player.stop);
    await ctx.run(ctx.downloads.refresh);
    expect(home.marks['ann/film'], containsPair('PlayCount', 2));
  });

  group('a server that takes long to fail', () {
    setUp(
      () => home
        ..isAway = true
        ..hold = (_) => Future.delayed(const Duration(seconds: 8)),
    );

    void begin() => unawaited(ctx.time.run(() => sut.player.play(BaseItemDto(home.items['film']!))));

    test('is not waited for when that is known', () async {
      unawaited(ctx.time.run(sut.client.look));
      await ctx.time.pass(hereWait);
      begin();
      await ctx.time.settle();
      expect(sut.device.sessions.single.uri, fileUri);
    });

    test('is waited for no longer than a second when it is not', () async {
      begin();
      await ctx.time.pass(hereWait);
      expect(sut.device.sessions.single.uri, fileUri);
    });
  });

  test('without the server the end of a film makes it watched', () async {
    home.isAway = true;
    await ctx.run(sut.client.look);
    await sut.play('film');
    await sut.goTo(const Duration(minutes: 49));
    await ctx.run(sut.player.stop);
    expect([for (final title in sut.here.watched) title.id], ['film']);
  });

  test('the version that is here is the one that plays', () async {
    (home.items['film']!['MediaSources']! as List<Object?>).insert(0, {
      'Id': 'larger',
      'Container': 'mkv',
      'Size': 9000,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'h264'},
      ],
    });
    await sut.play('film');
    expect(sut.uri, fileUri);
    expect(sut.player.playback.state.value.source?.id, 'film');
  });

  test('another version that someone chose comes from the server', () async {
    (home.items['film']!['MediaSources']! as List<Object?>).add({
      'Id': 'larger',
      'Container': 'mkv',
      'Size': 9000,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': 'h264'},
      ],
    });
    await sut.play('film', tracks: const TrackChoice(sourceId: 'larger'));
    expect(sut.uri.host, 'home');
  });

  group('a film whose file the server has replaced since', () {
    setUp(() {
      home.items['film']!['MediaSources'] = [
        {
          'Id': 'film',
          'Container': 'mkv',
          'Size': 777,
          'DefaultAudioStreamIndex': 2,
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
            {'Type': 'Audio', 'Codec': 'aac', 'Index': 1},
            {'Type': 'Audio', 'Codec': 'aac', 'Index': 2},
          ],
        },
      ];
    });

    test('plays from here with the tracks it has here', () async {
      await sut.play('film');
      expect(sut.uri, fileUri);
      final PlaybackState(:source, :audioIndex, :audioStreams) = sut.player.playback.state.value;
      expect((source?.size, audioStreams.length, audioIndex), (100, 1, null));
    });

    test('comes from the server when someone chose what is only in the new one', () async {
      await sut.play('film', tracks: const TrackChoice(sourceId: 'film', audioIndex: 2));
      expect(sut.uri.host, 'home');
      expect(sut.player.playback.state.value.audioIndex, 2);
    });
  });

  group('what comes from the server although the film is here', () {
    late List<Object?> limits;

    setUp(() async {
      home.items['film']!['MediaSources'] = [
        for (final (id, size) in [('film', 100), ('larger', 9000)])
          {
            'Id': id,
            'Container': 'mkv',
            'Size': size,
            'MediaStreams': [
              {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
              {'Type': 'Subtitle', 'Codec': 'dvdsub', 'Index': 1, 'IsTextSubtitleStream': false},
            ],
          },
      ];
      await ctx.take('film');
      home.requests.clear();
      limits = [];
      home.hold = (request) {
        if (request.uri.path.endsWith('/PlaybackInfo')) {
          limits.add((request.body! as Map<String, Object?>)['MaxStreamingBitrate']);
        }
        return null;
      };
    });

    for (final (name, tracks, isBroken) in [
      ('another version', const TrackChoice(sourceId: 'larger'), false),
      ('a picture with subtitles drawn into it', const TrackChoice(subtitleIndex: 1), false),
      ('what it makes of a file that does not play', const TrackChoice(), true),
    ]) {
      test('has the quality that someone chose: $name', () async {
        sut.preferences.maxBitrate.value = 4000000;
        if (isBroken) {
          sut.device.failures.add('broken');
        }
        await sut.play('film', tracks: tracks);
        await ctx.time.pass(const Duration(seconds: 5));
        expect(sut.uri.host, 'home');
        expect(limits, [4000000]);
        expect(sut.player.playback.state.value.maxBitrate, 4000000);
      });
    }

    test('is no more than the line can carry where nobody chose', () async {
      home
        ..isAtHome = false
        ..source.files.clear();
      await sut.play('film', tracks: const TrackChoice(sourceId: 'larger'));
      expect(home.requests.where((request) => request.contains('BitrateTest')), isNotEmpty);
    });

    test('has the quality that is chosen while the film plays from here', () async {
      await sut.play('film');
      await ctx.run(() => sut.player.setQuality(4000000));
      expect(sut.uri, fileUri);
      await ctx.run(sut.player.playback.drawInSubtitles);
      expect(limits, [4000000]);
    });
  });

  test('a file that this device does not play is left to the server', () async {
    ctx.capabilities = const PlaybackCapabilities(
      containers: ['mp4'],
      video: [VideoSupport(codec: 'h264')],
      audioCodecs: ['aac'],
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: ['h264'],
      segmentAudioCodecs: ['aac'],
    );
    await sut.play('film');
    expect(sut.uri.host, 'home');
  });

  test('a file that does not play after all is asked of the server', () async {
    sut.device.failures.add('broken');
    await sut.play('film');
    await ctx.time.pass(const Duration(seconds: 5));
    expect(sut.device.sessions.first.uri, fileUri);
    expect(sut.uri.path, '/videos/film/master.m3u8');
  });

  test('a file that breaks off after a while is opened here again', () async {
    await sut.play('film');
    for (var second = 1; second <= provenAfter.inSeconds + 5; second++) {
      await ctx.time.pass(const Duration(seconds: 1));
      await sut.goTo(Duration(seconds: second));
    }
    sut.device.current.emit(const PlayerFailed('odd'));
    await ctx.time.pass(const Duration(seconds: 5));
    expect(sut.device.sessions, hasLength(2));
    expect(sut.uri, fileUri);
  });

  test('a file that the decoder gives up on again and again goes on without the server', () async {
    home.isAway = true;
    await ctx.run(sut.client.look);
    await sut.play('film');
    for (var second = 1; second <= 3 * (provenAfter.inSeconds + 5); second++) {
      await ctx.time.pass(const Duration(seconds: 1));
      await sut.goTo(Duration(seconds: second));
      if (second % (provenAfter.inSeconds + 5) == 0) {
        sut.device.current.emit(const PlayerFailed('The decoder is gone', isDecoderLost: true));
        await ctx.time.pass(const Duration(seconds: 5));
      }
    }
    expect(sut.player.state.value.failure, isNull);
    expect(sut.device.sessions, hasLength(4));
    expect(sut.uri, fileUri);
  });

  group('subtitles that only the server can draw', () {
    setUp(() async {
      home.items['film']!['MediaSources'] = [
        {
          'Id': 'film',
          'Container': 'mkv',
          'Size': 100,
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
            {'Type': 'Audio', 'Codec': 'aac', 'Index': 1},
            {'Type': 'Subtitle', 'Codec': 'dvdsub', 'Index': 2, 'IsTextSubtitleStream': false},
          ],
        },
      ];
      await ctx.take('film');
      home.requests.clear();
    });

    test('are drawn by it while it is there', () async {
      await sut.play('film', tracks: const TrackChoice(subtitleIndex: 2));
      expect(sut.uri.host, 'home');
    });

    test('are done without when it is not', () async {
      home.isAway = true;
      await ctx.run(sut.client.look);
      await sut.play('film', tracks: const TrackChoice(subtitleIndex: 2));
      expect(sut.uri, fileUri);
    });

    test('hold a film up no longer than one question that nobody answers', () async {
      const answer = Duration(seconds: 8);
      home
        ..isAway = true
        ..hold = (_) => Future.delayed(answer);
      unawaited(ctx.time.run(sut.client.look));
      await ctx.time.pass(answer);
      unawaited(
        ctx.time.run(
          () => sut.player.play(BaseItemDto(home.items['film']!), tracks: const TrackChoice(subtitleIndex: 2)),
        ),
      );
      await ctx.time.pass(answer);
      expect(sut.device.sessions.single.uri, fileUri);
    });
  });

  test('nothing is asked beforehand for a film that is here', () async {
    await ctx.run(() => sut.player.prepare(BaseItemDto(home.items['film']!)));
    expect(home.requests.where((request) => request.contains('PlaybackInfo')), isEmpty);
    await ctx.run(() => sut.player.prepare(BaseItemDto(home.items['other']!)));
    expect(home.requests.where((request) => request.contains('PlaybackInfo')), hasLength(1));
  });
}
