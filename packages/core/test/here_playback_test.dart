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
  final person = PersonPreferences(MemoryStore(), 'p');
  final refused = RefusedFiles(MemoryStore());
  late final player = QueuePlayer(
    queue: queue,
    library: library,
    extras: VideoExtras(client: client, logger: ctx.logger),
    profile: Profile(client: client, logger: ctx.logger),
    connection: Connection(client: client, device: preferences, logger: ctx.logger, now: ctx.now),
    device: preferences,
    person: person,
    logger: ctx.logger,
    now: ctx.now,
    playback: Playback(
      client: client,
      player: device,
      planner: PlaybackPlanner(client: client, findCapabilities: () => ctx.capabilities, here: here, now: ctx.now),
      reporter: PlaybackReporter(client: client, logger: ctx.logger, queue: queue),
      files: HereFiles(files: FakeFiles(const {}), here: here, downloads: ctx.downloads),
      refused: refused,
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

    test('is made as someone put it together when they chose what is only in the new one', () async {
      sut.preferences.quality.value = const Quality.custom(CustomQuality(lines: 720));
      await sut.play('film', tracks: const TrackChoice(sourceId: 'film', audioIndex: 2));
      expect(sut.uri.path, contains('master.m3u8'));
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
        sut.preferences.quality.value = const Quality.upTo(4000000);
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

    test('is made as someone put it together, and asked for once', () async {
      sut.preferences.quality.value = const Quality.custom(CustomQuality(lines: 720));
      (home.items['film']!['MediaSources']! as List<Map<String, Object?>>).last['Protocol'] = 'File';
      const tracks = TrackChoice(sourceId: 'larger');
      await ctx.run(() => sut.player.prepare(BaseItemDto(home.items['film']!), tracks: tracks));
      await sut.play('film', tracks: tracks);
      expect(sut.uri.path, contains('master.m3u8'));
      expect(limits, hasLength(1));
    });

    test('is no more than the line can carry where nobody chose', () async {
      home
        ..isAtHome = false
        ..source.files.clear();
      await sut.play('film', tracks: const TrackChoice(sourceId: 'larger'));
      expect(home.requests.where((request) => request.contains('BitrateTest')), isNotEmpty);
    });

    test('has the quality that is chosen while the film plays from here', () async {
      await sut.play('film');
      await ctx.run(() => sut.player.setQuality(const Quality.upTo(4000000)));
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

  test('a film goes on from the smaller file that has taken the place of the one it played from', () async {
    await sut.play('film');
    for (var second = 1; second <= provenAfter.inSeconds + 5; second++) {
      await ctx.time.pass(const Duration(seconds: 1));
      await sut.goTo(Duration(seconds: second));
    }
    await ctx.take('film', quality: const Quality.upTo(1000000));
    await pumpEventQueue(times: 300);
    expect(ctx.files, {endsWith('.mp4')});

    sut.device.current.emit(const PlayerFailed('the file is gone'));
    await ctx.time.pass(const Duration(seconds: 5));
    expect(sut.uri, Uri.parse('file:///kept/${ctx.files.single}'));
    expect(sut.device.sessions, hasLength(2));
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

  group('sound that this device does not play', () {
    setUp(() async {
      home.items['film']!['MediaSources'] = [
        {
          'Id': 'film',
          'Container': 'mkv',
          'Size': 100,
          'MediaStreams': [
            {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
            {'Type': 'Audio', 'Codec': 'aac', 'Index': 1},
            {'Type': 'Audio', 'Codec': 'dts', 'Index': 2},
          ],
        },
      ];
      await ctx.take('film');
      home.requests.clear();
    });

    test('is converted by the server while it is there', () async {
      await sut.play('film', tracks: const TrackChoice(audioIndex: 2));
      expect(sut.uri.host, 'home');
      await sut.play('film', tracks: const TrackChoice(audioIndex: 1));
      expect(sut.uri, fileUri);
    });

    test('is no reason not to play the film when it is not', () async {
      home.isAway = true;
      await ctx.run(sut.client.look);
      await sut.play('film', tracks: const TrackChoice(audioIndex: 2));
      expect(sut.uri, fileUri);
    });
  });

  test('nobody asks the server beforehand for the subtitles of a film that is here', () async {
    for (final (id, isAsked) in [('film', false), ('other', true)]) {
      final [version] = home.items[id]!['MediaSources']! as List<Map<String, Object?>>;
      version['MediaStreams'] = [
        ...version['MediaStreams']! as List<Object?>,
        {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 2, 'IsTextSubtitleStream': true},
      ];
      if (!isAsked) {
        await ctx.take(id);
      }
      await sut.play(id);
      home.requests.clear();

      await ctx.run(sut.player.playback.expectSubtitles);

      expect(sut.player.playback.state.value.subtitleStreams, hasLength(1));
      expect(home.requests, isAsked ? contains('GET /Sessions') : isEmpty);
    }
  });

  group('the subtitles in another version than the one that is here', () {
    setUp(() {
      (home.items['film']!['MediaSources']! as List<Object?>).add({
        'Id': 'larger',
        'Container': 'mkv',
        'Size': 9000,
        'MediaStreams': [
          {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
          {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 1, 'IsTextSubtitleStream': true},
        ],
      });
    });

    test('come out of the file as it plays', () async {
      sut.device.inside = [(kind: SubtitleKind.text, language: null)];
      await sut.play('film', tracks: const TrackChoice(sourceId: 'larger'));

      await ctx.run(() => sut.player.playback.selectSubtitle(1));

      expect(sut.device.current.inner.keys, [0]);
      expect(home.requests.where((request) => request.contains('/Subtitles/')), isEmpty);
    });

    test('are asked for beforehand where the player keeps them to itself', () async {
      await sut.play('film', tracks: const TrackChoice(sourceId: 'larger'));
      home.requests.clear();

      await ctx.run(sut.player.playback.expectSubtitles);

      expect(home.requests, contains('GET /Sessions'));
    });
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
      expect(sut.player.playback.fileHere?.id, 'film');
    });

    test('leave nothing to choose from here while they are on', () async {
      await sut.play('film', tracks: const TrackChoice(subtitleIndex: 2));
      expect(sut.player.playback.fileHere, isNull);

      await ctx.run(() => sut.player.selectSubtitle(null));
      expect((sut.uri, sut.player.playback.fileHere?.id), (fileUri, 'film'));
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

  group('a copy that the server has made', () {
    late Uri copyUri;

    setUp(() async {
      home.add({'Id': 'film', 'Type': 'Movie'});
      home.items['film']!['MediaSources'] = [wmvOf('film', 90000)];
      await ctx.take('film');
      await pumpEventQueue(times: 300);
      copyUri = Uri.parse('file:///kept/${ctx.files.firstWhere((name) => name.contains('-film-'))}');
      home.requests.clear();
    });

    Future<void> goAway() async {
      home.isAway = true;
      await ctx.run(sut.client.look);
    }

    PlaybackState state() => sut.player.playback.state.value;

    Iterable<String> questions() => home.requests.where((request) => request.contains('PlaybackInfo'));

    test('plays from here, and the player is not asked for one of the tracks of the file', () async {
      await sut.play('film');
      expect(sut.uri, copyUri);
      expect(sut.device.current.log.where((entry) => entry.startsWith('audio')), isEmpty);
      expect((state().audioIndex, state().audioStreams.length, state().method), (1, 2, PlayMethod.directPlay));
      expect(state().copy?.isPictureKept, isTrue);
      expect(questions(), isEmpty);
      expect(sut.player.playback.isHere('film'), isTrue);
      expect(sut.player.findSound(BaseItemDto(home.items['film']!), state().source!), 1);
    });

    test('has nothing to do with what became of the file itself', () async {
      sut.refused.learn(MediaSourceInfo(wmvOf('film', 90000)), Delivery.repackaged);
      await sut.play('film');
      expect(sut.uri, copyUri);
    });

    test('is left for the sound of another track, which only the server has', () async {
      await sut.play('film');
      await sut.goTo(const Duration(seconds: 7));
      await ctx.run(() => sut.player.playback.selectAudio(2));
      expect(sut.uri.host, 'home');
      expect((state().audioIndex, state().copy), (2, null));
      expect(sut.player.playback.position.value, const Duration(seconds: 7));

      await ctx.run(() => sut.player.playback.selectAudio(1));
      expect(sut.uri, copyUri);
    });

    test('is left for what someone always wants to hear in this series', () async {
      home.items['film']!['SeriesId'] = 'series';
      final source = MediaSourceInfo(wmvOf('film', 90000));
      sut.person.rememberTracks('series', const SeriesTracks().withAudio(2, source));
      await sut.play('film');
      expect(sut.uri.host, 'home');
      expect(state().audioIndex, 2);
    });

    test('plays with its own sound when the server does not have the title any more', () async {
      final film = BaseItemDto(home.items['film']!);
      for (final status in [404, 500]) {
        home.statuses['/Items/film/PlaybackInfo'] = status;
        await ctx.run(() => sut.player.play(film, tracks: const TrackChoice(sourceId: 'film', audioIndex: 2)));
        expect(sut.player.state.value.failure, isNull);
        expect(sut.uri, copyUri);
        expect(state().audioIndex, 1);
      }
    });

    group('whose tracks the server counts anew, since there are subtitles beside the video', () {
      setUp(() {
        final streams = wmvOf('film', 90000)['MediaStreams']! as List<Map<String, Object?>>;
        home.items['film']!['MediaSources'] = [
          {
            ...wmvOf('film', 90000),
            'MediaStreams': [
              {'Type': 'Subtitle', 'Codec': 'srt', 'Index': 0, 'IsExternal': true, 'Path': '/film.srt'},
              for (final (index, stream) in streams.indexed) {...stream, 'Index': index + 1},
            ],
            'DefaultAudioStreamIndex': 2,
          },
        ];
      });

      for (final isAway in [false, true]) {
        test('has the sound that it has ${isAway ? 'without' : 'with'} the server', () async {
          await sut.play('film');
          if (isAway) {
            await goAway();
            await sut.play('film');
          }
          expect(sut.uri, copyUri);
          expect(state().audioIndex, 2);
          expect(state().audioStreams.map((track) => (track.index, track.language)), [(2, 'eng'), (3, 'deu')]);
          expect(questions(), isEmpty);
        });
      }

      test('is left for the other track, and taken again for its own', () async {
        await sut.play('film', tracks: const TrackChoice(sourceId: 'film', audioIndex: 3));
        expect(sut.uri.host, 'home');
        await ctx.run(() => sut.player.playback.selectAudio(2));
        expect(sut.uri, copyUri);
      });
    });

    test('goes on with its own sound while the server is away, and says so', () async {
      await sut.play('film');
      await goAway();
      await ctx.run(() => sut.player.playback.selectAudio(2));
      expect(sut.uri, copyUri);
      expect(state().audioIndex, 1);
      expect(sut.player.state.value.failure, isNull);
    });

    test('plays with the sound that was chosen when there is another copy with that', () async {
      home.add({'Id': 'list', 'Type': 'Playlist'});
      home.playlists['list'] = ['film'];
      final offer = await ctx.run(() => ctx.of().look(BaseItemDto(home.items['list']!), DownloadKind.whole));
      await ctx.run(() => ctx.of().add(offer, audioIndex: 2));
      await pumpEventQueue(times: 300);
      expect(ctx.files.where((name) => name.contains('-film-')), hasLength(2));

      await goAway();
      await sut.play('film');
      final otherUri = sut.uri;
      expect((otherUri.scheme, otherUri == copyUri, state().audioIndex), ('file', false, 2));
      for (final (index, uri) in [(1, copyUri), (2, otherUri)]) {
        await ctx.run(() => sut.player.playback.selectAudio(index));
        expect((sut.uri, state().audioIndex), (uri, index));
        expect(TitleCopy.of(sut.player.playback.fileHere!)?.audioIndex, index);
      }
    });

    test('is nothing to choose while the sound of another track is on', () async {
      await sut.play('film', tracks: const TrackChoice(audioIndex: 2));
      expect((sut.uri.host, sut.player.playback.fileHere), ('home', null));

      await ctx.run(() => sut.player.selectAudio(1));
      expect((sut.uri, sut.player.playback.fileHere?.id), (copyUri, 'film'));
    });

    test('that does not play is left to the server, and that says nothing about the file', () async {
      sut.device.failures.add(FakePlayer.refusal);
      await sut.play('film');
      await ctx.time.pass(const Duration(seconds: 5));
      expect(sut.device.sessions.first.uri, copyUri);
      expect(sut.uri.host, 'home');
      for (var second = 1; second <= provenAfter.inSeconds + 5; second++) {
        await ctx.time.pass(const Duration(seconds: 1));
        await sut.goTo(Duration(seconds: second));
      }
      expect(sut.refused.find(state().source), isNull);
    });

    test('is asked about beforehand only for other sound', () async {
      final film = BaseItemDto(home.items['film']!);
      await ctx.run(() => sut.player.prepare(film));
      expect(questions(), isEmpty);
      await ctx.run(() => sut.player.prepare(film, tracks: const TrackChoice(sourceId: 'film', audioIndex: 2)));
      expect(questions(), hasLength(1));
    });
  });

  group('the screen while a copy of an HDR film plays', () {
    for (final isPictureKept in [true, false]) {
      test(isPictureKept ? 'is in HDR as with the file' : 'is not when the picture was converted', () async {
        final picture = {'Codec': isPictureKept ? 'h264' : 'vc1', 'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'};
        ctx.capabilities = const PlaybackCapabilities(
          containers: ['mp4'],
          video: [
            VideoSupport(codec: 'h264', ranges: [VideoRangeType.sdr, VideoRangeType.hdr10]),
          ],
          audioCodecs: ['aac'],
          segmentFormat: SegmentFormat.fmp4,
          segmentVideoCodecs: ['h264'],
          segmentAudioCodecs: ['aac'],
        );
        home.add({'Id': 'film', 'Type': 'Movie'});
        home.items['film']!['MediaSources'] = [wmvOf('film', 90000, picture: picture)];
        await ctx.take('film');
        await pumpEventQueue(times: 300);
        await sut.play('film');
        expect(sut.uri.scheme, 'file');
        await sut.goTo(const Duration(seconds: 1));
        await ctx.time.pass(const Duration(seconds: 1));
        expect(sut.player.playback.isInHdr.value, isPictureKept);
      });
    }
  });

  group('a film that is here, and somebody wants it from the server', () {
    const custom = CustomQuality(codec: 'h264', lines: 720, most: 3000000);
    PlaybackState state() => sut.player.playback.state.value;

    test('comes from there in the quality they choose, for this time', () async {
      await sut.play('film');
      expect(sut.player.playback.isFromHere, isTrue);

      await ctx.run(() => sut.player.playFromServer(const Quality.custom(custom)));

      expect(sut.player.playback.isFromHere, isFalse);
      expect(sut.uri.path, contains('master.m3u8'));
      expect(state().quality, const Quality.custom(custom));
      expect(sut.preferences.quality.value, Quality.best, reason: 'nobody chose that for everything');
      expect(sut.person.customQuality.value, custom);
    });

    test('is still known to be here meanwhile', () async {
      await sut.play('film');
      expect(sut.player.playback.fileHere?.id, 'film');

      await ctx.run(() => sut.player.playFromServer(Quality.best));
      expect(sut.player.playback.fileHere?.id, 'film');

      await sut.play('other');
      expect(sut.player.playback.fileHere, isNull);
    });

    test('goes on in the version that is here when another one was on', () async {
      (home.items['film']!['MediaSources']! as List<Object?>).insert(0, {
        'Id': 'larger',
        'Container': 'mkv',
        'Size': 9000,
        'MediaStreams': [
          {'Type': 'Video', 'Codec': 'h264'},
        ],
      });
      await sut.play('film', tracks: const TrackChoice(sourceId: 'larger'));
      await sut.goTo(const Duration(minutes: 20));
      expect((sut.uri.host, sut.player.playback.fileHere?.id), ('home', 'film'));

      await ctx.run(() => sut.player.playFromServer(null));

      expect((sut.uri, state().source?.id), (fileUri, 'film'));
      expect(sut.player.playback.position.value, const Duration(minutes: 20));
    });

    test('is not offered from here when this device was seen not to play the file', () async {
      final file = BaseItemDto(home.items['film']!).mediaSources.single;
      sut.refused.learn(file, Delivery.repackaged);
      await sut.play('film');

      expect((sut.uri.host, sut.player.playback.fileHere), ('home', null));
    });

    test('is not offered from here once the server has replaced the file, and that is on', () async {
      final [file] = (home.items['film']!['MediaSources']! as List<Object?>).cast<Map<String, Object?>>();
      home.items['film']!['MediaSources'] = [
        {
          ...file,
          'Size': 777,
          'MediaStreams': [
            ...file['MediaStreams']! as List<Object?>,
            {'Type': 'Audio', 'Codec': 'aac', 'Index': 2},
          ],
        },
      ];
      await sut.play('film', tracks: const TrackChoice(sourceId: 'film', audioIndex: 2));

      expect((sut.uri.host, sut.player.playback.fileHere), ('home', null));
    });

    test('comes as the file that the server has', () async {
      await sut.play('film');

      await ctx.run(() => sut.player.playFromServer(Quality.best));

      expect((sut.uri.host, sut.uri.path), ('home', '/Videos/film/stream.mkv'));
    });

    test('plays from here again, and so does the next one', () async {
      await sut.play('film');
      await ctx.run(() => sut.player.playFromServer(Quality.best));
      await ctx.run(() => sut.player.playFromServer(null));
      expect(sut.uri, fileUri);

      await ctx.run(() => sut.player.playFromServer(Quality.best));
      await sut.play('film');
      expect(sut.uri, fileUri);
    });

    test('plays from here whatever was chosen for everything', () async {
      sut.preferences.quality.value = const Quality.custom(custom);

      await sut.play('film');

      expect(sut.uri, fileUri);
    });
  });

  test('nothing is asked beforehand for a film that is here', () async {
    await ctx.run(() => sut.player.prepare(BaseItemDto(home.items['film']!)));
    expect(home.requests.where((request) => request.contains('PlaybackInfo')), isEmpty);
    await ctx.run(() => sut.player.prepare(BaseItemDto(home.items['other']!)));
    expect(home.requests.where((request) => request.contains('PlaybackInfo')), hasLength(1));
  });
}
