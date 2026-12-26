import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'growing_session_test.dart' show FakeRelay;

const _hdr10 = (range: VideoRangeType.hdr10, isConverted: false);
const _sdr = (range: VideoRangeType.sdr, isConverted: false);
const _converted = (range: VideoRangeType.sdr, isConverted: true);
const _minute = Duration(minutes: 1);
const _length = Duration(minutes: 90);

const testCapabilities = PlaybackCapabilities(
  containers: ['mkv', 'mp4'],
  video: [VideoSupport(codec: 'h264', maxLevel: 51)],
  audioCodecs: ['aac', 'ac3'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
);

class FakeSession implements PlayerSession {
  FakeSession(this.uri, this._player);

  final Uri uri;
  final FakePlayer _player;
  final log = <String>[];
  final _events = StreamController<PlayerEvent>.broadcast(sync: true);
  Duration position = Duration.zero;
  Arrival arrival = const Arrival();
  Completer<void>? holdSeek;
  Completer<Duration>? holdPosition;
  Completer<void>? holdClose;
  bool canSeek = true;

  /// The subtitles in the file that somebody listens to, by their place.
  final inner = <int, StreamController<List<InnerPiece>>>{};

  /// Where it was told that it will begin.
  Duration? preparedFor;

  /// Says yes to every jump and stays where it is.
  bool isIgnoringSeeks = false;

  /// Where the next jump ends, whatever it is told.
  Duration? landing;

  /// Where jumps really ended.
  final landings = <Duration>[];

  /// While the player is on its way.
  void Function()? onSeek;
  bool isClosed = false;

  bool get isConverted => uri.path.endsWith('.m3u8');

  void emit(PlayerEvent event) => _events.add(event);

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) async {
    preparedFor = start;
    log.add('prepare');
    await _player.holdPrepare?.future;
    if (_player.serverRefusals > 0) {
      _player.serverRefusals--;
      throw const StreamRefused('500');
    }
    if (_player.failures.isNotEmpty) {
      final reason = _player.failures.removeAt(0);
      if (reason != null) {
        throw PlayerException(reason, isRefusal: reason == FakePlayer.refusal);
      }
    }
  }

  @override
  Future<void> play() async {
    log.add('play');
    await _player.holdPlay?.future;
  }

  @override
  Future<void> pause() async => log.add('pause');

  @override
  Future<void> seek(Duration target) async {
    log.add('seek ${target.inSeconds}');
    onSeek?.call();
    await holdSeek?.future;
    if (!canSeek) {
      throw const PlayerException('No answer from the player');
    }

    position = isIgnoringSeeks ? position : landing ?? _player._findLanding(target);
    landing = null;
    landings.add(position);
  }

  @override
  Future<bool> selectAudio(int? Function(int count) find) async {
    final ordinal = find(_player.audioCount);
    if (ordinal == null) {
      return false;
    }

    log.add('audio $ordinal');
    return _player.canSelectAudio;
  }

  @override
  Future<List<InnerTrack>> listSubtitles() async => _player.inside;

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) {
    final cues = inner[place] = StreamController(sync: true, onCancel: () => log.add('leaves subtitles $place'));
    return cues.stream;
  }

  @override
  Future<void> setVolume(double volume) async => log.add('volume ${volume.toStringAsFixed(2)}');

  @override
  Future<bool> setSpeed(double speed) async {
    log.add('speed $speed');
    return _player.canSetSpeed;
  }

  @override
  Future<Duration> getPosition() async => await holdPosition?.future ?? position;

  @override
  Future<ShownRange?> getShownRange() async => _player.shown;

  @override
  Future<PictureWork?> getPictureWork() async => null;

  @override
  Future<Arrival> getArrival() async => arrival;

  @override
  Future<void> setBitrate(int bitrate) async => log.add('bitrate $bitrate');

  @override
  Future<void> close() async {
    log.add('close');
    await holdClose?.future;
    isClosed = true;
  }
}

class FakePlayer implements VideoPlayer {
  /// One entry per prepare: a reason to fail, or null to succeed.
  final failures = <String?>[];

  /// How many of the next streams the server has nothing for.
  int serverRefusals = 0;

  /// The reason of a player that does not know the file.
  static const refusal = 'refused';
  final sessions = <FakeSession>[];
  Completer<void>? holdPrepare;
  Completer<void>? holdPlay;
  bool canSelectAudio = true;

  /// The subtitles that the player finds in its file.
  List<InnerTrack> inside = const [];

  /// How many audio tracks the player says there are.
  int audioCount = 2;

  /// How many of the next players never finish a seek.
  int stuckSeeks = 0;
  bool canSeek = true;
  bool isIgnoringSeeks = false;
  Duration startsAt = Duration.zero;

  /// How far apart the places are where the picture can start. A jump ends at the next one.
  Duration? startsEvery;
  void Function(FakeSession session)? onOpen;

  /// How many times opening fails before it works.
  int openFailures = 0;
  bool isMissing = false;
  bool canSetSpeed = true;
  bool? isGrowing;
  ExpectedPicture? picture;
  bool? hasSound;
  bool? isSoundAlone;
  PictureShape shape = PictureShape.fit;

  /// How often it was told that nothing follows.
  int rests = 0;

  /// Everything it was told about what follows.
  final expected = <NextSong?>[];
  ShownRange? shown;

  FakeSession get current => sessions.last;

  Duration _findLanding(Duration target) => switch (startsEvery) {
    final Duration step => step * (target.inMicroseconds / step.inMicroseconds).ceil(),
    null => target,
  };

  @override
  void setPictureShape(PictureShape shape) => this.shape = shape;

  @override
  void rest() => rests++;

  @override
  void expect(NextSong? next) => expected.add(next);

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    if (isMissing) {
      throw const PlayerMissing('no graphics');
    }

    if (openFailures > 0) {
      openFailures--;
      throw const PlayerException('No player');
    }

    this.isGrowing = isGrowing;
    this.picture = picture;
    this.hasSound = hasSound;
    this.isSoundAlone = isSoundAlone;
    final session = FakeSession(uri, this)
      ..position = startsAt
      ..canSeek = canSeek
      ..isIgnoringSeeks = isIgnoringSeeks;
    if (stuckSeeks > 0) {
      stuckSeeks--;
      session.holdSeek = Completer();
    }
    onOpen?.call(session);
    sessions.add(session);
    return session;
  }
}

class TestContext {
  TestContext({
    this.isDirect = true,
    bool canConvert = true,
    int? bitrate = 20000000,
    Duration length = _length,
    Object? playbackInfo,
    PlayerTurns? turns,
    OpenStreams? streams,
    String address = 'http://server',
    ServerRoute? route,
    this.relay,
    this.capabilities = testCapabilities,
    String container = 'mov,mp4',
    Map<String, Object?> video = const {'Codec': 'h264'},
    Map<String, Object?> firstAudio = const {'Codec': 'aac'},
    Map<String, Object?> secondAudio = const {'Codec': 'ac3'},
    ShownRanges? ranges,
    RefusedFiles? refused,
    SubtitleShifts? shifts,
    Observable<SubtitleLook>? subtitleLook,
    Observable<bool>? following,
    List<Map<String, Object?>> attachments = const [],
    UserPolicy? policy,
    DevicePreferences? device,
  }) {
    final source = {
      'Id': 'source1',
      'Container': container,
      'RunTimeTicks': length.inTicks,
      'Bitrate': bitrate,
      'DefaultAudioStreamIndex': 1,
      'DefaultSubtitleStreamIndex': -1,
      'SupportsDirectPlay': isDirect,
      'SupportsTranscoding': canConvert,
      'TranscodingUrl': '/videos/item1/master.m3u8?ApiKey=token',
      'MediaStreams': [
        {'Type': 'Video', 'Index': 0, 'BitRate': 8000000, ...video},
        {'Type': 'Audio', 'Index': 1, ...firstAudio},
        {'Type': 'Audio', 'Index': 2, ...secondAudio},
        {'Type': 'Subtitle', 'Index': 3, 'Codec': 'subrip', 'IsTextSubtitleStream': true},
        {'Type': 'Subtitle', 'Index': 4, 'Codec': 'dvdsub', 'IsTextSubtitleStream': false},
        {'Type': 'Subtitle', 'Index': 5, 'Codec': 'ass', 'IsTextSubtitleStream': true, 'Language': 'dan'},
        {'Type': 'Subtitle', 'Index': 6, 'Codec': 'PGSSUB', 'IsTextSubtitleStream': false},
      ],
      'MediaAttachments': attachments,
    };
    item = BaseItemDto({
      'Id': 'item1',
      'MediaSources': [source],
    });
    server = FakeServer({
      'POST /Items/item1/PlaybackInfo':
          playbackInfo ??
          {
            'PlaySessionId': 'session1',
            'MediaSources': [source],
          },
      'POST /Items/item2/PlaybackInfo': {
        'PlaySessionId': 'session2',
        'MediaSources': [source],
      },
      'POST /Sessions/Playing': 204,
      'POST /Sessions/Playing/Progress': 204,
      'POST /Sessions/Playing/Stopped': 204,
      'DELETE /Videos/ActiveEncodings': 204,
      'POST /LiveStreams/Close': 204,
      'GET /Videos/item1/source1/Subtitles/3/0/Stream.js': {
        'TrackEvents': [
          {'Text': '<i>Hello</i>', 'StartPositionTicks': _minute.inTicks, 'EndPositionTicks': (_minute * 2).inTicks},
        ],
      },
      'GET /Videos/item1/source1/Subtitles/5/0/Stream.js': {
        'TrackEvents': [
          {'Text': r'{\i1}Hej', 'StartPositionTicks': _minute.inTicks, 'EndPositionTicks': (_minute * 2).inTicks},
        ],
      },
    });
    final client = server.client(address: address, route: route);
    sut = Playback(
      client: client,
      player: player,
      planner: PlaybackPlanner(
        client: client,
        findCapabilities: () => capabilities,
        findPolicy: () => policy,
        device: device,
      ),
      reporter: PlaybackReporter(client: client, logger: logger, queue: queue, onStopped: (_) => stops++),
      files: files,
      logger: logger,
      turns: turns,
      streams: streams,
      relay: relay,
      ranges: ranges,
      refused: refused,
      shifts: shifts,
      subtitleLook: subtitleLook,
      isScreenFollowing: following,
      now: () => now,
    );
    sut.notices.listen(notices.add);
  }

  final bool isDirect;
  PlaybackCapabilities capabilities;
  final PlaylistRelay? relay;
  late final BaseItemDto item;
  late final FakeServer server;
  late final Playback sut;
  final player = FakePlayer();
  final files = FakeFiles({});
  final queue = PlayQueue();
  final logger = MemoryLogger();
  final notices = <PlaybackNotice>[];
  var now = DateTime(2026);
  var stops = 0;

  PlaybackPhase get phase => sut.state.value.phase;

  Iterable<Map<String, Object?>> bodies(String path) =>
      server.to(path).map((request) => request.body! as Map<String, Object?>);

  /// Whether the server might leave the video as it is, for every time it was asked to deliver it.
  List<Object?> get streamCopies => [
    for (final body in bodies('/Items/item1/PlaybackInfo')) body['AllowVideoStreamCopy'],
  ];

  /// Moves the clock and the picture, then lets playback notice.
  Future<void> advance(Duration by, {bool isMoving = true}) async {
    now = now.add(by);
    if (isMoving) {
      player.current.position += by;
    }
    await sut.tick();
    await settle();
  }

  Future<void> settle() => pumpEventQueue();
}

void main() {
  group('start', () {
    test('plays the original file and reports it', () async {
      final ctx = TestContext();

      await ctx.sut.start(ctx.item);
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.current.uri.path, '/Videos/item1/stream.mov');
      expect(ctx.player.current.log, ['prepare', 'audio 0', 'play']);
      expect(ctx.bodies('/Sessions/Playing').single, containsPair('PlayMethod', 'DirectPlay'));
    });

    test('names the source and tracks, without which the server promises unplayable audio', () async {
      final ctx = TestContext();

      await ctx.sut.start(ctx.item);

      expect(
        ctx.bodies('/Items/item1/PlaybackInfo').single,
        allOf(
          containsPair('MediaSourceId', 'source1'),
          containsPair('AudioStreamIndex', 1),
          containsPair('SubtitleStreamIndex', -1),
        ),
      );
    });

    test('tells the player which shape the picture is meant to have, and how many there are a second', () async {
      final ctx = TestContext(video: const {'Codec': 'h264', 'AspectRatio': '16:9', 'ReferenceFrameRate': 23.976});

      await ctx.sut.start(ctx.item);

      expect(ctx.player.picture, (aspectRatio: 16 / 9, frameRate: 23.976, mayScreenFollow: true));
    });

    test('leaves the screen as it is for whoever switched that off, from the next film on', () async {
      final isScreenFollowing = Observable(true);
      final ctx = TestContext(video: const {'Codec': 'h264', 'ReferenceFrameRate': 24}, following: isScreenFollowing);
      await ctx.sut.start(ctx.item);
      expect(ctx.player.picture?.mayScreenFollow, isTrue);

      isScreenFollowing.value = false;
      await ctx.sut.start(ctx.item);

      expect(ctx.player.picture, (aspectRatio: null, frameRate: 24, mayScreenFollow: false));
    });

    for (final (what, isDirect, isExternal, hasSound) in [
      ('is in the file', true, false, true),
      ('lies beside the file', true, true, false),
      ('comes from the server, which may have found none after all', false, false, false),
    ]) {
      test('tells the player ${hasSound ? 'to miss' : 'nothing of'} sound that $what', () async {
        final sound = {'Codec': 'mp2', 'IsExternal': isExternal};
        final ctx = TestContext(isDirect: isDirect, firstAudio: sound, secondAudio: sound);

        await ctx.sut.start(ctx.item);

        expect(ctx.player.hasSound, hasSound);
      });
    }

    for (final (what, version, list) in [
      ('all pieces of a film', {'RunTimeTicks': _length.inTicks}, 'main.m3u8'),
      ('the pieces so far of a channel', {'IsInfiniteStream': true}, 'live.m3u8'),
      ('the pieces so far of a film whose length nobody knows', <String, Object?>{}, 'live.m3u8'),
    ]) {
      test('gives a player that takes no other list that of $what', () async {
        final ctx = TestContext(
          playbackInfo: {
            'MediaSources': [
              {'Id': 'source1', 'TranscodingUrl': '/videos/item1/master.m3u8?Tag=a', ...version},
            ],
          },
          capabilities: const PlaybackCapabilities(
            containers: ['mp4'],
            video: [VideoSupport(codec: 'h264')],
            audioCodecs: ['aac'],
            segmentFormat: SegmentFormat.fmp4,
            segmentVideoCodecs: ['h264'],
            segmentAudioCodecs: ['aac'],
            opensPieceLists: true,
          ),
        );

        await ctx.sut.start(ctx.item);

        expect('${ctx.player.current.uri}', 'http://server/videos/item1/$list?Tag=a&ApiKey=token');
        expect(ctx.player.isGrowing, list == 'live.m3u8');
      });
    }

    test('goes by what the device can play by now, and leaves alone what plays', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);

      ctx.capabilities = PlaybackCapabilities(
        containers: testCapabilities.containers,
        video: testCapabilities.video,
        audioCodecs: const ['aac', 'truehd'],
        segmentFormat: testCapabilities.segmentFormat,
        segmentVideoCodecs: testCapabilities.segmentVideoCodecs,
        segmentAudioCodecs: testCapabilities.segmentAudioCodecs,
      );
      await ctx.advance(const Duration(seconds: 5));
      expect(ctx.player.sessions, hasLength(1));
      await ctx.sut.start(ctx.item);

      final sound = ctx
          .bodies('/Items/item1/PlaybackInfo')
          .map(
            (body) => DeviceProfile(body['DeviceProfile']! as Map<String, Object?>).directPlayProfiles.first.audioCodec,
          );
      expect(sound, [testCapabilities.audioCodecs.join(','), 'aac,truehd']);
    });

    test('plays the version whose position it was given, not the one the server lists first', () async {
      final ctx = TestContext();
      final sources = ctx.item.json['MediaSources']! as List<Object?>;
      final versions = BaseItemDto({
        ...ctx.item.json,
        'MediaSources': [
          {...sources.single! as Map<String, Object?>, 'Id': 'other'},
          {...sources.single! as Map<String, Object?>, 'Id': 'item1'},
        ],
      });

      await ctx.sut.start(versions);
      expect(ctx.sut.state.value.source?.id, 'item1');
      await ctx.sut.start(versions, tracks: const TrackChoice(sourceId: 'other', audioIndex: 2, subtitleIndex: -1));

      expect(ctx.sut.state.value.source?.id, 'other');
      expect(ctx.sut.state.value.audioIndex, 2);
    });

    test('waits for the player of whoever was watching before', () async {
      final turns = PlayerTurns();
      final before = TestContext(turns: turns);
      final ctx = TestContext(turns: turns);
      await before.sut.start(before.item);
      final holdClose = before.player.current.holdClose = Completer();

      unawaited(before.sut.stop());
      final started = ctx.sut.start(ctx.item);
      await ctx.settle();
      expect(ctx.player.sessions, isEmpty);
      holdClose.complete();
      await started;

      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('waits for the player to be free before opening the next video', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      final hold = ctx.player.current.holdClose = Completer();

      final stopped = ctx.sut.stop();
      final started = ctx.sut.start(ctx.item);
      await ctx.settle();
      expect(ctx.player.sessions, hasLength(1));
      hold.complete();
      await (stopped, started).wait;

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('moves to the resume point before the picture starts', () async {
      final ctx = TestContext();

      await ctx.sut.start(ctx.item, from: _minute);

      expect(ctx.player.current.log, ['prepare', 'audio 0', 'seek 60', 'play']);
      expect(ctx.player.current.preparedFor, _minute);
    });

    test('fails when the item has no media', () async {
      final ctx = TestContext();

      await ctx.sut.start(const BaseItemDto({'Id': 'item1'}));

      expect(ctx.sut.state.value.problem, PlaybackProblem.unplayable);
      expect(ctx.player.sessions, isEmpty);
    });

    for (final (answer, problem) in [
      (const ServerUnreachable(''), PlaybackProblem.serverUnreachable),
      (403, PlaybackProblem.notAllowed),
      ({'MediaSources': <Object>[], 'ErrorCode': 'NotAllowed'}, PlaybackProblem.notAllowed),
      ({'MediaSources': <Object>[], 'ErrorCode': 'NoCompatibleStream'}, PlaybackProblem.unplayable),
    ]) {
      test('explains the answer $answer as ${problem.name}', () async {
        final ctx = TestContext(playbackInfo: answer);

        await ctx.sut.start(ctx.item);

        expect(ctx.phase, PlaybackPhase.failed);
        expect(ctx.sut.state.value.problem, problem);
      });
    }

    test('asks for no other way when there is no player', () async {
      final ctx = TestContext();
      ctx.player.isMissing = true;

      await ctx.sut.start(ctx.item);

      expect(ctx.sut.state.value.problem, PlaybackProblem.noPlayer);
      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
      expect(ctx.logger.errors.single, contains('no graphics'), reason: 'only the log can tell what is missing');
    });

    test('reports the previous item under its own name when the next one starts', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      await ctx.sut.start(BaseItemDto({...ctx.item.json, 'Id': 'item2'}));
      await ctx.settle();

      final stopped = ctx.bodies('/Sessions/Playing/Stopped').single;
      expect(stopped, containsPair('ItemId', 'item1'));
      expect(stopped, containsPair('PositionTicks', _minute.inTicks));
      expect(ctx.bodies('/Sessions/Playing').last, containsPair('ItemId', 'item2'));
    });
  });

  group('recovery', () {
    test('steps down to repackaging, then converting, at the same position', () async {
      final ctx = TestContext()..player.failures.addAll(['no', 'no', null]);

      await ctx.sut.start(ctx.item, from: _minute);

      final requests = ctx.bodies('/Items/item1/PlaybackInfo').toList();
      expect(requests.map((body) => body['EnableDirectPlay']), [true, false, false]);
      expect(requests.map((body) => body['AllowVideoStreamCopy']), [true, true, false]);
      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.notices, everyElement(PlaybackNotice.deliveryChanged));
    });

    test('gives up after the last step', () async {
      final ctx = TestContext()..player.failures.addAll(['no', 'no', 'no']);

      await ctx.sut.start(ctx.item);

      expect(ctx.phase, PlaybackPhase.failed);
      expect(ctx.player.sessions, hasLength(3));
      expect(ctx.player.sessions.every((session) => session.isClosed), isTrue);
    });

    test('tries the same delivery again when it had been playing well', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      ctx.player.current.emit(const PlayerFailed('connection lost'));
      await ctx.settle();

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.notices, isEmpty);
    });

    test('tries the same delivery again when it had been playing well further back than where it began', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute * 60);
      await ctx.sut.seekTo(_minute * 40);
      await ctx.advance(_minute);

      ctx.player.current.emit(const PlayerFailed('connection lost'));
      await ctx.settle();

      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.player.current.log, contains('seek ${41 * 60}'));
      expect(ctx.notices, isEmpty);
    });

    test('does not take a jump ahead for having played well', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.seekTo(_minute * 40);
      await ctx.advance(const Duration(seconds: 1));

      ctx.player.current.emit(const PlayerFailed('Not supported'));
      await ctx.settle();

      expect(ctx.player.current.isConverted, isTrue);
    });

    group('of a decoder', () {
      Future<void> lose(TestContext ctx, {required int seconds}) async {
        for (var second = 0; second < seconds; second++) {
          await ctx.advance(const Duration(seconds: 1));
        }
        ctx.player.current.emit(const PlayerFailed('The decoder is gone', isDecoderLost: true));
        await ctx.settle();
      }

      test('is an accident once, and the fault of the file when it comes again', () async {
        final ctx = TestContext();
        await ctx.sut.start(ctx.item);

        await lose(ctx, seconds: 30);
        expect(ctx.player.current.isConverted, isFalse);
        expect(ctx.notices, isEmpty);

        await lose(ctx, seconds: 30);
        expect(ctx.sut.state.value.phase, PlaybackPhase.playing);
        expect(ctx.player.current.log, contains('seek 60'));
        expect(ctx.streamCopies.last, isFalse);
        expect(ctx.notices, [PlaybackNotice.deliveryChanged]);
      });

      test('is not mended by what the server only packs anew', () async {
        final ctx = TestContext();
        await ctx.sut.start(ctx.item);

        await lose(ctx, seconds: 30);
        await lose(ctx, seconds: 5);

        expect(ctx.player.sessions, hasLength(3));
        expect(ctx.streamCopies.last, isFalse);
      });

      test('says nothing about any other failure, nor about the next video', () async {
        final ctx = TestContext();
        await ctx.sut.start(ctx.item);
        await lose(ctx, seconds: 30);
        await ctx.advance(_minute);
        ctx.player.current.emit(const PlayerFailed('connection lost'));
        await ctx.settle();
        expect(ctx.player.current.isConverted, isFalse);

        await ctx.sut.start(ctx.item);
        await lose(ctx, seconds: 30);

        expect(ctx.player.current.isConverted, isFalse);
      });

      test('has to be lived with where the server converts nothing', () async {
        final direct = TestContext().server.answers['POST /Items/item1/PlaybackInfo'];
        const refusal = {'MediaSources': <Object>[], 'ErrorCode': 'NoCompatibleStream'};
        final ctx = TestContext(playbackInfo: Sequence([direct, direct, refusal, direct, direct, direct]));
        await ctx.sut.start(ctx.item);

        for (var times = 0; times < 4; times++) {
          await lose(ctx, seconds: 30);
          expect(ctx.phase, PlaybackPhase.playing, reason: '$times');
          expect(ctx.player.current.isConverted, isFalse, reason: '$times');
        }
        expect(ctx.notices, isEmpty);
      });

      test('has to be lived with where what the server makes does not play either', () async {
        final ctx = TestContext();
        await ctx.sut.start(ctx.item);
        await lose(ctx, seconds: 30);

        ctx.player.failures.add('nothing came');
        await lose(ctx, seconds: 30);

        expect(ctx.phase, PlaybackPhase.playing);
        expect(ctx.player.current.isConverted, isFalse);
      });
    });

    test('acts on a failure that arrives while the video is getting ready', () async {
      final ctx = TestContext()..player.holdPrepare = Completer();
      unawaited(ctx.sut.start(ctx.item));
      await ctx.settle();

      ctx.player.current.emit(const PlayerFailed('Not supported audio codec'));
      ctx.player.holdPrepare!.complete();
      ctx.player.holdPrepare = null;
      await ctx.settle();

      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('treats an end far from the real end as a failure', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      ctx.player.current.emit(const PlayerEnded());
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.sessions, hasLength(2));
    });

    group('an end shortly before the real one', () {
      const long = Duration(hours: 3);

      /// Plays a film of three hours until so long before its end, where the player says that it is over.
      Future<TestContext> end(Duration left) async {
        final ctx = TestContext(length: long);
        await ctx.sut.start(ctx.item, from: long - left - _minute);
        await ctx.advance(_minute);
        ctx.player.current.emit(const PlayerEnded());
        await ctx.settle();
        return ctx;
      }

      test('is a failure too when there are minutes left', () async {
        final ctx = await end(_minute * 8);

        expect(ctx.phase, PlaybackPhase.playing);
        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.player.current.log, contains('seek ${(long - _minute * 8).inSeconds}'));
      });

      test(
        'is the end when it comes again at the same place, because the file may be wrong about its length',
        () async {
          final ctx = await end(_minute * 8);
          await ctx.advance(const Duration(seconds: 1));

          ctx.player.current.emit(const PlayerEnded());
          await ctx.settle();

          expect(ctx.phase, PlaybackPhase.ended);
        },
      );

      test('is a failure again when it comes further on', () async {
        final ctx = await end(_minute * 8);
        await ctx.advance(_minute);

        ctx.player.current.emit(const PlayerEnded());
        await ctx.settle();

        expect(ctx.phase, PlaybackPhase.playing);
      });

      test('is the end when hardly anything is left', () async {
        final ctx = await end(const Duration(seconds: 90));

        expect(ctx.phase, PlaybackPhase.ended);
      });
    });

    test('falls back when the player cannot switch to the wanted track', () async {
      final ctx = TestContext()..player.canSelectAudio = false;

      await ctx.sut.start(ctx.item);

      expect(ctx.player.current.isConverted, isTrue);
    });

    test('resumes at the same position after a retry', () async {
      final ctx = TestContext(playbackInfo: const Sequence([ServerUnreachable(''), ServerUnreachable('')]));
      await ctx.sut.start(ctx.item, from: _minute);

      await ctx.sut.retry();

      expect(ctx.sut.position.value, _minute);
      expect(ctx.phase, PlaybackPhase.failed);
    });
  });

  group('a video in HDR', () {
    const vp9 = {'Codec': 'vp9', 'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'};
    late MemoryStore store;
    setUp(() => store = MemoryStore());

    TestContext given({
      ShownRange? shown,
      Map<String, Object?> video = vp9,
      String software = '1',
      bool isDirect = true,
    }) => TestContext(
      video: video,
      isDirect: isDirect,
      ranges: ShownRanges(store, software: software),
    )..player.shown = shown;

    /// Long enough for the screen to be asked twice.
    Future<void> watch(TestContext ctx) async {
      await ctx.advance(const Duration(seconds: 2));
      await ctx.advance(const Duration(seconds: 2));
    }

    test('is converted from where it was when the screen shows it without HDR', () async {
      final ctx = given(shown: _sdr);
      await ctx.sut.start(ctx.item, from: _minute);

      await watch(ctx);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.player.current.log, contains('seek 64'));
      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('AllowVideoStreamCopy', false));
      expect(ctx.notices, [PlaybackNotice.deliveryChanged]);
    });

    for (final (name, shown, video) in [
      ('the screen shows it as it was made', _hdr10, vp9),
      ('the device does not say what it shows', null, vp9),
      ('the player converts it by itself', _converted, vp9),
      ('it has no HDR', _sdr, {'Codec': 'vp9', 'VideoRange': 'SDR', 'VideoRangeType': 'SDR'}),
    ]) {
      test('stays as it is when $name', () async {
        final ctx = given(shown: shown, video: video);
        await ctx.sut.start(ctx.item);

        await watch(ctx);

        expect(ctx.player.sessions, hasLength(1));
        expect(ctx.notices, isEmpty);
      });
    }

    test('is not remembered as bright, nor as pale, when the player converts it by itself', () async {
      final ctx = given(shown: _converted);
      await ctx.sut.start(ctx.item);

      await watch(ctx);

      expect(store.values, isEmpty);
    });

    test('is converted at once the next time', () async {
      final first = given(shown: _sdr);
      await first.sut.start(first.item);
      await watch(first);

      final ctx = given(shown: _sdr);
      await ctx.sut.start(ctx.item);

      expect(ctx.player.sessions.single.isConverted, isTrue);
    });

    test('is tried again after an update of the device', () async {
      final first = given(shown: _sdr);
      await first.sut.start(first.item);
      await watch(first);

      final ctx = given(shown: _hdr10, software: '2');
      await ctx.sut.start(ctx.item);
      await watch(ctx);

      expect(ctx.player.sessions.single.isConverted, isFalse);
    });

    test('plays without HDR when the server cannot convert it', () async {
      final ctx = given(shown: _sdr);
      ctx.server.answers['POST /Items/item1/PlaybackInfo'] = Sequence([
        ctx.server.answers['POST /Items/item1/PlaybackInfo'],
        {'MediaSources': <Object?>[], 'ErrorCode': 'NoCompatibleStream'},
        ctx.server.answers['POST /Items/item1/PlaybackInfo'],
      ]);
      await ctx.sut.start(ctx.item);

      await watch(ctx);
      await watch(ctx);

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.isConverted, isFalse);
    });

    test('plays without HDR when the player refuses what the server made of it', () async {
      final ctx = given(shown: _sdr);
      await ctx.sut.start(ctx.item);
      ctx.player.failures.add('Not supported format');

      await watch(ctx);
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.current.isConverted, isFalse);
    });

    group('is not taken for pale', () {
      const still = Duration(seconds: 2);
      const moment = Duration(milliseconds: 100);

      for (final (name, begin) in <(String, Future<void> Function(TestContext))>[
        (
          'while the picture has yet to move',
          (ctx) async {
            await ctx.advance(still, isMoving: false);
            await ctx.advance(still, isMoving: false);
          },
        ),
        (
          'when it has only just moved after that',
          (ctx) async {
            await ctx.advance(still, isMoving: false);
            await ctx.advance(moment);
            await ctx.advance(still, isMoving: false);
          },
        ),
        (
          'right after a pause at the start',
          (ctx) async {
            await ctx.sut.pause();
            ctx.now = ctx.now.add(still);
            await ctx.sut.play();
            await ctx.advance(moment);
            await ctx.advance(moment);
          },
        ),
        (
          'right after a jump',
          (ctx) async {
            await ctx.advance(moment * 9);
            await ctx.sut.seekTo(_minute);
            await ctx.advance(moment);
            await ctx.advance(moment);
          },
        ),
      ]) {
        test(name, () async {
          final ctx = given(shown: _sdr);
          await ctx.sut.start(ctx.item);

          await begin(ctx);

          expect(ctx.player.sessions, hasLength(1));
          expect(store.values, isEmpty);
        });
      }

      test('when the screen takes a moment to change', () async {
        final ctx = given(shown: _sdr);
        await ctx.sut.start(ctx.item);
        await ctx.advance(still);
        ctx.player.shown = _hdr10;

        await watch(ctx);

        expect(ctx.player.sessions, hasLength(1));
        expect(ShownRanges(store, software: '1').isPale(ctx.sut.state.value.source), isFalse);
      });
    });

    group('brightens the screen', () {
      Future<TestContext> play({ShownRange? shown, bool isDirect = true, Map<String, Object?> video = vp9}) async {
        final ctx = given(shown: shown, isDirect: isDirect, video: video);
        await ctx.sut.start(ctx.item);
        expect(ctx.sut.isInHdr.value, isFalse, reason: 'nothing was seen yet');
        await ctx.advance(const Duration(milliseconds: 500));
        return ctx;
      }

      for (final (name, shown, isDirect, isBright) in [
        ('when the device says so', (range: VideoRangeType.hlg, isConverted: false), false, true),
        ('not when the device shows ordinary colours', _sdr, true, false),
        ('not when the player converts it by itself', _converted, true, false),
        ('when the device says nothing and plays the file itself', null, true, true),
        ('not when the device says nothing and the server may have converted it', null, false, false),
      ]) {
        test(name, () async {
          final ctx = await play(shown: shown, isDirect: isDirect);

          expect(ctx.sut.isInHdr.value, isBright);
        });
      }

      test('not without HDR in the video', () async {
        final ctx = await play(video: const {'Codec': 'h264', 'VideoRange': 'SDR', 'VideoRangeType': 'SDR'});

        expect(ctx.sut.isInHdr.value, isFalse);
      });

      test('also while paused, until the player is closed', () async {
        final ctx = await play(shown: _hdr10);
        await ctx.sut.pause();
        await ctx.advance(_minute, isMoving: false);
        expect(ctx.sut.isInHdr.value, isTrue);

        await ctx.sut.stop();

        expect(ctx.sut.isInHdr.value, isFalse);
      });
    });

    for (final (what, isCopied) in [('is converted', true), ('stays as it is', false)]) {
      test('$what when the server ${isCopied ? 'only repackaged' : 'already converted'} it', () async {
        final ctx = given(shown: _sdr, isDirect: false);
        ctx.server.answers['GET /Sessions'] = [
          {
            'TranscodingInfo': {'IsVideoDirect': isCopied},
          },
        ];
        await ctx.sut.start(ctx.item);

        await watch(ctx);

        expect(ctx.player.sessions, hasLength(isCopied ? 2 : 1));
        expect(store.values, isCopied ? isNotEmpty : isEmpty);
      });
    }

    test('is checked again at another quality', () async {
      final ctx = given(shown: _sdr, isDirect: false);
      ctx.server.answers['GET /Sessions'] = [
        {
          'TranscodingInfo': {'IsVideoDirect': false},
        },
      ];
      await ctx.sut.start(ctx.item);
      await watch(ctx);

      ctx.server.answers['GET /Sessions'] = [
        {
          'TranscodingInfo': {'IsVideoDirect': true},
        },
      ];
      await ctx.sut.setMaxBitrate(null);
      await watch(ctx);

      expect(ctx.player.sessions, hasLength(3));
      expect(store.values, isNotEmpty);
    });

    test('goes back to how it was made when the server is too slow to convert it, and stays so', () async {
      final ctx = given(shown: _sdr);
      await ctx.sut.start(ctx.item);
      await watch(ctx);

      await ctx.advance(stallLimit, isMoving: false);
      expect(ctx.player.current.isConverted, isTrue, reason: 'a smaller picture may do');
      await ctx.advance(stallLimit, isMoving: false);
      expect(ctx.player.current.isConverted, isFalse);

      await watch(ctx);
      await ctx.sut.start(ctx.item);
      await watch(ctx);

      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.player.sessions, hasLength(5));
    });
  });

  group('SubtitleShifts', () {
    const source = MediaSourceInfo({'Id': 'source1'});
    MediaStream track(int index, [String title = 'English']) => MediaStream({'Index': index, 'DisplayTitle': title});
    late SubtitleShifts sut;
    setUp(() => sut = SubtitleShifts(MemoryStore()));

    test('belong to one track of one version', () {
      sut.keep(source, track(3), const Duration(seconds: 1));

      expect(sut.find(source, track(3)), const Duration(seconds: 1));
      expect(sut.find(source, track(4)), Duration.zero);
      expect(sut.find(source, track(3, 'Danish')), Duration.zero);
      expect(sut.find(const MediaSourceInfo({'Id': 'other'}), track(3)), Duration.zero);
    });

    test('forget the oldest, and those that were taken back', () {
      for (var index = 0; index < SubtitleShifts.limit; index++) {
        sut.keep(source, track(index), const Duration(seconds: 1));
      }
      sut
        ..keep(source, track(0), const Duration(seconds: 2))
        ..keep(source, track(2), Duration.zero)
        ..keep(source, track(100), const Duration(seconds: 1))
        ..keep(source, track(101), const Duration(seconds: 1));

      expect(sut.find(source, track(0)), const Duration(seconds: 2));
      expect(sut.find(source, track(1)), Duration.zero);
      expect(sut.find(source, track(2)), Duration.zero);
      expect(sut.find(source, track(3)), const Duration(seconds: 1));
    });
  });

  group('ShownRanges', () {
    MediaSourceInfo source(String id, {String codec = 'vp9'}) => MediaSourceInfo({
      'Id': id,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': codec, 'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'},
      ],
    });
    late ShownRanges sut;
    setUp(() => sut = ShownRanges(MemoryStore()));

    test('takes two pale videos of a kind for all of them', () {
      sut.learn(source('a'), isBright: false);
      expect((sut.isPale(source('a')), sut.isPale(source('c'))), (true, false));

      sut.learn(source('b'), isBright: false);

      expect((sut.isPale(source('c')), sut.isPale(source('c', codec: 'hevc'))), (true, false));
    });

    test('takes pale ones for exceptions once another of the kind had HDR', () {
      sut
        ..learn(source('a'), isBright: false)
        ..learn(source('b'), isBright: false)
        ..learn(source('c'), isBright: true);

      expect((sut.isPale(source('a')), sut.isPale(source('d'))), (true, false));
    });

    test('takes back what it learnt about a video that has HDR after all', () {
      sut
        ..learn(source('a'), isBright: false)
        ..learn(source('a'), isBright: true);

      expect(sut.isPale(source('a')), isFalse);
    });
  });

  group('retry', () {
    test('changes nothing for an item without media', () async {
      final ctx = TestContext();
      await ctx.sut.start(const BaseItemDto({'Id': 'item1'}));

      await ctx.sut.retry();

      expect(ctx.phase, PlaybackPhase.failed);
      expect(ctx.player.sessions, isEmpty);
    });
  });

  group('pause', () {
    test('counts while the player is still starting', () async {
      final ctx = TestContext()..player.holdPlay = Completer();
      final done = ctx.sut.start(ctx.item);
      await ctx.settle();

      await ctx.sut.pause();
      ctx.player.holdPlay!.complete();
      await done;

      expect(ctx.phase, PlaybackPhase.paused);
      expect(ctx.player.current.log.last, 'pause');
    });
  });

  test('an end that is said before it has begun means nothing', () async {
    final ctx = TestContext()..player.holdPlay = Completer();
    final done = ctx.sut.start(ctx.item);
    await ctx.settle();

    ctx.player.current.emit(const PlayerEnded());
    ctx.player.holdPlay!.complete();
    await done;

    expect(ctx.phase, PlaybackPhase.playing);
  });

  group('when the device takes the sound away', () {
    Future<TestContext> given() async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);
      ctx.player.current.log.clear();
      ctx.player.current.emit(const PlayerInterrupted());
      await ctx.settle();
      return ctx;
    }

    test('it is paused, here and for the server, and the player is not told to', () async {
      final ctx = await given();

      expect(ctx.phase, PlaybackPhase.paused);
      expect(ctx.sut.isPaused.value, isTrue);
      expect(ctx.sut.isInterrupted, isTrue);
      expect(ctx.player.current.log, isEmpty);
      expect(ctx.bodies('/Sessions/Playing/Progress').last['IsPaused'], isTrue);
    });

    test('standing still is no reason to open it again', () async {
      final ctx = await given();

      await ctx.advance(stallLimit, isMoving: false);
      await ctx.advance(stallLimit, isMoving: false);

      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.sut.state.value.isStalled, isFalse);
      expect(ctx.notices, isEmpty);
    });

    test('says when the device lets it go on, and leaves that to others', () async {
      final ctx = await given();
      var releases = 0;
      ctx.sut.releases.listen((_) => releases++);

      ctx.player.current.emit(const PlayerReleased());

      expect(releases, 1);
      expect(ctx.phase, PlaybackPhase.paused);
    });

    test('going on asks the device, which may say no again', () async {
      final ctx = await given();

      await ctx.sut.togglePause();
      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.current.log, ['play']);
      ctx.player.current.emit(const PlayerInterrupted());

      expect(ctx.phase, PlaybackPhase.paused);
      expect(ctx.sut.isInterrupted, isTrue);
    });

    test('a pause since then is the wish of whoever paused it', () async {
      final ctx = await given();

      await ctx.sut.pause();

      expect(ctx.player.current.log, ['pause'], reason: 'else the player would go on by itself');
      expect(ctx.phase, PlaybackPhase.paused);
      expect(ctx.sut.isInterrupted, isFalse);
    });

    test('what is paused already stays the wish of whoever paused it', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.pause();

      ctx.player.current.emit(const PlayerInterrupted());

      expect(ctx.sut.isInterrupted, isFalse);
    });

    test('another speed waits until it goes on', () async {
      final ctx = await given();

      await ctx.sut.setSpeed(1.5);
      expect(ctx.player.current.log, isEmpty);
      await ctx.sut.play();

      expect(ctx.player.current.log, ['play', 'speed 1.5']);
    });

    test('a video that has to be opened again waits for someone', () async {
      final ctx = await given();
      final interrupted = ctx.player.current;

      await ctx.sut.setMaxBitrate(4000000);
      interrupted.emit(const PlayerReleased());

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.log, isNot(contains('play')));
      expect(ctx.phase, PlaybackPhase.paused);
      expect(ctx.sut.isInterrupted, isFalse);
    });

    test('that says nothing about what is played next', () async {
      final ctx = await given();

      await ctx.sut.stop();
      expect(ctx.sut.isPaused.value, isFalse);
      await ctx.sut.start(ctx.item);

      expect(ctx.phase, PlaybackPhase.playing);
    });

    group('before it has begun', () {
      Future<(TestContext, Future<void>)> given() async {
        final ctx = TestContext()..player.holdPlay = Completer();
        final done = ctx.sut.start(ctx.item);
        await ctx.settle();
        ctx.player.current.emit(const PlayerInterrupted());
        return (ctx, done);
      }

      test('it opens paused', () async {
        final (ctx, done) = await given();
        expect(ctx.phase, PlaybackPhase.loading);

        ctx.player.holdPlay!.complete();
        await done;
        await ctx.settle();

        expect(ctx.phase, PlaybackPhase.paused);
        expect(ctx.bodies('/Sessions/Playing').single['IsPaused'], isTrue);
      });

      test('going on asks the device once more', () async {
        final (ctx, done) = await given();

        ctx.player.current.log.clear();
        unawaited(ctx.sut.play());
        ctx.player.holdPlay!.complete();
        await done;

        expect(ctx.player.current.log, ['play']);
        expect(ctx.phase, PlaybackPhase.playing);
      });
    });
  });

  group('stalls', () {
    test('opens the video again when a seek gets stuck, without lowering the quality', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      ctx.player.current.holdSeek = Completer();
      unawaited(ctx.sut.seekTo(_minute));

      await ctx.advance(seekLimit, isMoving: false);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.notices, isEmpty);
    });

    test('wait longer for a seek in a video that the server has to make first', () async {
      final ctx = TestContext(isDirect: false);
      await ctx.sut.start(ctx.item);
      ctx.player.current.holdSeek = Completer();
      unawaited(ctx.sut.seekTo(_minute));

      await ctx.advance(convertedSeekLimit - const Duration(seconds: 1), isMoving: false);
      expect(ctx.player.sessions, hasLength(1));
      await ctx.advance(const Duration(seconds: 1), isMoving: false);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.log, contains('seek 60'));
    });

    test('open a paused video again when its seek gets stuck, and leave it paused', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.pause();
      await ctx.advance(_minute, isMoving: false);
      ctx.player.current.holdSeek = Completer();
      unawaited(ctx.sut.seekTo(_minute));

      await ctx.advance(seekLimit - const Duration(seconds: 1), isMoving: false);
      expect(ctx.player.sessions, hasLength(1));
      await ctx.advance(const Duration(seconds: 1), isMoving: false);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.phase, PlaybackPhase.paused);
    });

    group('on the way to where someone stopped', () {
      late HeldTimers timers;
      late TestContext ctx;
      setUp(() {
        timers = HeldTimers();
        ctx = TestContext()..player.stuckSeeks = 1;
      });

      /// With a video that the server makes, and a player that begins every video at its beginning.
      FakeRelay beginInPieces() {
        final relay = FakeRelay()..seconds = List.filled(40, 3);
        ctx = TestContext(
          isDirect: false,
          relay: relay,
          capabilities: const PlaybackCapabilities(
            containers: ['mkv'],
            video: [VideoSupport(codec: 'h264', maxLevel: 51)],
            audioCodecs: ['aac'],
            segmentFormat: SegmentFormat.ts,
            segmentVideoCodecs: ['h264'],
            segmentAudioCodecs: ['aac'],
            beginsAnywhere: false,
          ),
        )..player.stuckSeeks = 1;
        return relay;
      }

      test(
        'open the video once more as it was',
        () => timers.run(() async {
          unawaited(ctx.sut.start(ctx.item, from: _minute));

          await timers.elapse(seekLimit);

          expect(ctx.phase, PlaybackPhase.playing);
          expect(ctx.player.sessions, hasLength(2));
          expect(ctx.player.current.log, contains('seek 60'));
          expect(ctx.player.current.isConverted, isFalse);
          expect(ctx.notices, isEmpty);
        }),
      );

      test(
        'open the list of a converted one where they stopped, so that the server does not begin twice again',
        () => timers.run(() async {
          final relay = beginInPieces();
          unawaited(ctx.sut.start(ctx.item, from: _minute));
          await timers.elapse(convertedSeekLimit);

          expect(ctx.phase, PlaybackPhase.playing);
          expect(ctx.player.sessions, hasLength(2));
          expect(ctx.player.current.log, isNot(contains(startsWith('seek'))));
          expect(RegExp(r'x\d+\.ts').firstMatch(await relay.offered!())![0], 'x20.ts');
          expect(ctx.sut.position.value, _minute);
        }),
      );

      test(
        'do not take a player that is slow to close for a stuck one, after someone jumped before it was ready',
        () => timers.run(() async {
          beginInPieces();
          unawaited(ctx.sut.start(ctx.item, from: _minute));
          await timers.elapse(Duration.zero);
          final hold = ctx.player.holdPrepare = Completer();
          await timers.elapse(convertedSeekLimit);
          final holdClose = ctx.player.current.holdClose = Completer();
          await ctx.sut.seekTo(_minute ~/ 2);
          hold.complete();

          await timers.elapse(convertedSeekLimit + const Duration(seconds: 5));
          expect(ctx.player.sessions, hasLength(2));
          final holdNext = ctx.player.holdPrepare = Completer();
          holdClose.complete();
          await timers.elapse(convertedSeekLimit - const Duration(seconds: 1));
          expect(ctx.notices, isEmpty);
          expect(ctx.player.sessions, hasLength(3));
          holdNext.complete();
          await timers.elapse(Duration.zero);

          expect(ctx.phase, PlaybackPhase.playing);
          expect(ctx.sut.position.value, _minute ~/ 2);
          expect(timers.delays, isEmpty);
        }),
      );

      test(
        'try another way when the player that follows a slow one gets stuck as well',
        () => timers.run(() async {
          beginInPieces();
          unawaited(ctx.sut.start(ctx.item, from: _minute));
          await timers.elapse(Duration.zero);
          final hold = ctx.player.holdPrepare = Completer();
          await timers.elapse(convertedSeekLimit);
          final holdClose = ctx.player.current.holdClose = Completer();
          await ctx.sut.seekTo(_minute ~/ 2);
          hold.complete();
          await timers.elapse(convertedSeekLimit);
          ctx.player.holdPrepare = Completer();
          holdClose.complete();
          await timers.elapse(Duration.zero);

          await timers.elapse(convertedSeekLimit);

          expect(ctx.logger.errors, [endsWith('No answer to the first seek')]);
        }),
      );

      test(
        'try another way after the second time, which a slow server gets longer for',
        () => timers.run(() async {
          ctx.player.stuckSeeks = 3;
          unawaited(ctx.sut.start(ctx.item, from: _minute));
          await timers.elapse(seekLimit);
          expect(ctx.player.current.isConverted, isFalse);

          await timers.elapse(seekLimit);
          expect(ctx.player.sessions, hasLength(3));
          expect(ctx.player.current.isConverted, isTrue);
          expect(ctx.notices, [PlaybackNotice.deliveryChanged]);

          await timers.elapse(convertedSeekLimit - const Duration(seconds: 1));
          expect(ctx.player.sessions, hasLength(3));
          await timers.elapse(const Duration(seconds: 1));

          expect(ctx.phase, PlaybackPhase.playing);
          expect(ctx.player.sessions, hasLength(4));
        }),
      );
    });

    test('keep the target when the stuck seek fails after all', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      final stuck = ctx.player.current..canSeek = false;
      final hold = stuck.holdSeek = Completer();
      unawaited(ctx.sut.seekTo(_minute));
      final prepare = ctx.player.holdPrepare = Completer();
      unawaited(ctx.advance(seekLimit, isMoving: false));
      await ctx.settle();

      hold.complete();
      await ctx.settle();
      prepare.complete();
      await ctx.settle();

      expect(ctx.sut.position.value, _minute);
      expect(ctx.player.current.log, contains('seek 60'));
    });

    test('do not bring playback back after it was stopped', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      final hold = ctx.player.current.holdPosition = Completer();
      ctx.now = ctx.now.add(stallLimit);
      final tick = ctx.sut.tick();

      await ctx.sut.stop();
      hold.completeError(const PlayerException('Closed'));
      await tick;

      expect(ctx.phase, PlaybackPhase.stopped);
      expect(ctx.player.sessions, hasLength(1));
    });

    test('notices a player that does not even say where it is any more', () async {
      final timers = HeldTimers();
      await timers.run(() async {
        final ctx = TestContext();
        await ctx.sut.start(ctx.item);
        await ctx.advance(_minute);
        final hold = ctx.player.current.holdPosition = Completer();
        Future<void> ask() async {
          ctx.now = ctx.now.add(positionLimit);
          final tick = ctx.sut.tick();
          await timers.elapse(positionLimit);
          await tick;
        }

        await ask();
        expect(ctx.sut.state.value.isStalled, isTrue);
        ctx.player.current.holdPosition = null;
        hold.complete(_minute);
        await ctx.advance(const Duration(seconds: 1));
        expect(ctx.sut.state.value.isStalled, isFalse);
        expect(ctx.player.sessions, hasLength(1));

        ctx.player.current.holdPosition = Completer();
        for (var second = 0; second < stallLimit.inSeconds; second++) {
          await ask();
        }

        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.sut.position.value, _minute + const Duration(seconds: 1));
      });
    });

    test('lowers the quality after a long stall and keeps the position', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      await ctx.advance(const Duration(seconds: 5), isMoving: false);
      expect(ctx.sut.state.value.isStalled, isTrue);
      expect(ctx.player.sessions, hasLength(1));
      await ctx.advance(stallLimit, isMoving: false);

      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('MaxStreamingBitrate', 15000000));
      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.notices, [PlaybackNotice.qualityLowered]);
      expect(ctx.sut.state.value.maxBitrate, isNull);
    });

    test('goes back to the original when the server refuses to convert', () async {
      const refusal = {'MediaSources': <Object>[], 'ErrorCode': 'NoCompatibleStream'};
      final direct = TestContext().server.answers['POST /Items/item1/PlaybackInfo'];
      final ctx = TestContext(playbackInfo: Sequence([direct, refusal, direct]));
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      await ctx.advance(stallLimit, isMoving: false);

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.current.isConverted, isFalse);
    });

    group('open the video again as it is', () {
      /// Plays a video that the server does not convert, and lets the picture stand still for the first time.
      Future<TestContext> stall() async {
        const refusal = {'MediaSources': <Object>[], 'ErrorCode': 'NoCompatibleStream'};
        final direct = TestContext().server.answers['POST /Items/item1/PlaybackInfo'];
        final ctx = TestContext(playbackInfo: Sequence([direct, refusal, direct]));
        await ctx.sut.start(ctx.item);
        await ctx.advance(_minute);
        await ctx.advance(stallLimit, isMoving: false);
        return ctx;
      }

      test('when there is no lower quality, each time after a longer wait', () async {
        final ctx = await stall();
        final before = ctx.player.sessions.length;

        await ctx.advance(stallLimit, isMoving: false);
        expect(ctx.player.sessions, hasLength(before + 1));
        await ctx.advance(stallLimit, isMoving: false);
        expect(ctx.player.sessions, hasLength(before + 1));
        await ctx.advance(stallLimit, isMoving: false);

        expect(ctx.player.sessions, hasLength(before + 2));
        expect(ctx.player.current.log, contains('seek 60'));
        expect(ctx.notices, [PlaybackNotice.qualityLowered]);
      });

      test('without a longer wait once it played well again', () async {
        final ctx = await stall();
        await ctx.advance(stallLimit, isMoving: false);
        await ctx.advance(_minute);
        final before = ctx.player.sessions.length;

        await ctx.advance(stallLimit, isMoving: false);

        expect(ctx.player.sessions, hasLength(before + 1));
      });

      test('when it has the lowest quality already', () async {
        final ctx = TestContext();
        await ctx.sut.start(ctx.item, maxBitrate: qualitySteps.last);

        await ctx.advance(stallLimit, isMoving: false);

        expect(ctx.player.sessions, hasLength(2));
        expect(ctx.notices, isEmpty);
      });

      group('by what comes in meanwhile:', () {
        const needed = 20000000;

        /// The picture stands still while [rate] bits of video come in every second.
        Future<void> wait(TestContext ctx, Duration time, {required num rate}) async {
          for (var second = 0; second < time.inSeconds; second++) {
            final received = ctx.player.current.arrival.received ?? 0;
            ctx.player.current.arrival = Arrival(received: received + (rate * lineOverhead / 8).ceil());
            await ctx.advance(const Duration(seconds: 1), isMoving: false);
          }
        }

        /// Has played well since it was opened the last time.
        Future<(TestContext, int)> play() async {
          final ctx = await stall();
          await ctx.advance(_minute);
          return (ctx, ctx.player.sessions.length);
        }

        for (final share in [0.55, 0.8, 0.99]) {
          test('not while it is $share of what the video needs', () async {
            final (ctx, before) = await play();

            await wait(ctx, stallLimit * (1 / share), rate: needed * share);
            expect(ctx.sut.state.value.isStalled, isTrue);
            await ctx.advance(const Duration(seconds: 1));

            expect(ctx.player.sessions, hasLength(before));
            expect(ctx.sut.state.value.isStalled, isFalse);
          });
        }

        test('after twice the time when it is still too little', () async {
          final (ctx, before) = await play();

          await wait(ctx, stallLimit * 2 - const Duration(seconds: 1), rate: needed / 2);
          expect(ctx.player.sessions, hasLength(before));
          await wait(ctx, const Duration(seconds: 1), rate: needed / 2);

          expect(ctx.player.sessions, hasLength(before + 1));
          expect(ctx.player.current.isConverted, isFalse);
        });

        for (final (name, rate) in [('next to nothing', restingRate / 2), ('all it needs', needed)]) {
          test('after the usual time when it is $name', () async {
            final (ctx, before) = await play();

            await wait(ctx, stallLimit - const Duration(seconds: 1), rate: rate);
            expect(ctx.player.sessions, hasLength(before));
            await wait(ctx, const Duration(seconds: 1), rate: rate);

            expect(ctx.player.sessions, hasLength(before + 1));
          });
        }

        for (final (name, seconds, rate) in [
          ('the line broke', 5, needed * 0.8),
          ('there is no room', 3, needed * 4),
        ]) {
          test('after the usual time when it stopped coming because $name', () async {
            final (ctx, before) = await play();
            await wait(ctx, Duration(seconds: seconds), rate: rate);

            await wait(ctx, stallLimit - Duration(seconds: seconds + 1), rate: 0);
            expect(ctx.player.sessions, hasLength(before));
            await wait(ctx, const Duration(seconds: 1), rate: 0);

            expect(ctx.player.sessions, hasLength(before + 1));
          });
        }

        test('not when nothing came for a moment', () async {
          final (ctx, before) = await play();
          await wait(ctx, const Duration(seconds: 10), rate: needed * 0.8);

          await wait(ctx, arrivalGapLimit - const Duration(seconds: 1), rate: 0);

          expect(ctx.player.sessions, hasLength(before));
        });

        test('after the usual time when it came before the picture last moved', () async {
          final (ctx, before) = await play();
          await wait(ctx, const Duration(seconds: 10), rate: needed * 0.8);
          await ctx.advance(const Duration(seconds: 1));

          await wait(ctx, stallLimit, rate: 0);

          expect(ctx.player.sessions, hasLength(before + 1));
        });

        test('after the usual time when it is all that a converted video needs', () async {
          final ctx = TestContext(isDirect: false);
          await ctx.sut.start(ctx.item, maxBitrate: qualitySteps.last);

          await wait(ctx, stallLimit, rate: qualitySteps.last);

          expect(ctx.player.sessions, hasLength(2));
        });

        test('but not where a lower quality is left', () async {
          final ctx = TestContext();
          await ctx.sut.start(ctx.item);

          await wait(ctx, stallLimit, rate: needed * 0.8);

          expect(ctx.notices, [PlaybackNotice.qualityLowered]);
        });
      });
    });

    test('does not count a pause as a stall', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.pause();
      await ctx.advance(const Duration(hours: 1), isMoving: false);
      await ctx.sut.play();
      await ctx.advance(const Duration(milliseconds: 500), isMoving: false);

      expect(ctx.sut.state.value.isStalled, isFalse);
      expect(ctx.player.sessions, hasLength(1));
    });
  });

  group('seekTo', () {
    test('shows the target at once and skips the ones in between', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      final hold = ctx.player.current.holdSeek = Completer();

      final done = [for (var step = 1; step <= 4; step++) ctx.sut.seekBy(const Duration(seconds: 10))];
      expect(ctx.sut.position.value, const Duration(seconds: 40));
      hold.complete();
      await Future.wait(done);

      expect(ctx.player.current.log.where((entry) => entry.startsWith('seek')), ['seek 10', 'seek 40']);
    });

    test('is not undone by a position read before it', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      final hold = ctx.player.current.holdPosition = Completer();
      final tick = ctx.sut.tick();

      await ctx.sut.seekTo(_minute);
      hold.complete(const Duration(seconds: 1));
      await tick;

      expect(ctx.sut.position.value, _minute);
    });

    test('goes back to the real position when the player refuses, and there is no other way', () async {
      final ctx = TestContext(isDirect: false);
      await ctx.sut.start(ctx.item);
      await ctx.advance(const Duration(seconds: 5));
      ctx.player.current.canSeek = false;

      await ctx.sut.seekTo(_minute);
      await ctx.settle();

      expect(ctx.sut.position.value, const Duration(seconds: 5));
      expect(ctx.bodies('/Sessions/Playing/Progress').last['PositionTicks'], const Duration(seconds: 5).inTicks);
    });

    test('keeps a newer target that arrives while a refusal is being handled', () async {
      final ctx = TestContext(isDirect: false);
      await ctx.sut.start(ctx.item);
      ctx.player.current.canSeek = false;
      final hold = ctx.player.current.holdPosition = Completer();
      final done = ctx.sut.seekTo(_minute);
      await ctx.settle();

      ctx.player.current.canSeek = true;
      unawaited(ctx.sut.seekTo(_minute * 2));
      hold.complete(Duration.zero);
      await done;

      expect(ctx.sut.position.value, _minute * 2);
      expect(ctx.player.current.log.last, 'seek 120');
    });

    test('stays inside the video', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);

      await ctx.sut.seekBy(-_minute);
      expect(ctx.sut.position.value, Duration.zero);
      await ctx.sut.seekTo(_length + _minute);
      expect(ctx.sut.position.value, _length);
    });

    test('is honoured while the video is still loading', () async {
      final ctx = TestContext()..player.holdPrepare = Completer();
      unawaited(ctx.sut.start(ctx.item));
      await ctx.settle();

      await ctx.sut.seekTo(_minute);
      ctx.player.holdPrepare!.complete();
      await ctx.settle();

      expect(ctx.player.current.log, contains('seek 60'));
    });

    test('goes back to the beginning, too, while a player opens that begins where the viewer was', () async {
      final ctx = TestContext()..player.holdPrepare = Completer();
      unawaited(ctx.sut.start(ctx.item, from: _minute));
      await ctx.settle();

      await ctx.sut.seekTo(Duration.zero);
      ctx.player.holdPrepare!.complete();
      await ctx.settle();

      expect(ctx.player.current.preparedFor, _minute);
      expect(ctx.player.current.log, ['prepare', 'audio 0', 'seek 0', 'play']);
      expect(ctx.sut.position.value, Duration.zero);
    });
  });

  group('tracks', () {
    test('switches audio inside the original file', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);

      await ctx.sut.selectAudio(2);

      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.player.current.log, contains('audio 1'));
    });

    for (final (name, extra) in [
      ('of a kind the device does not play', {'Codec': 'dts'}),
      ('with more channels than the device has', {'Codec': 'ac3', 'Channels': 8}),
    ]) {
      test('has the server convert a track $name, although the file plays as it is', () async {
        final ctx = TestContext(secondAudio: extra);
        await ctx.sut.start(ctx.item);

        await ctx.sut.selectAudio(2);

        final request = ctx.bodies('/Items/item1/PlaybackInfo').last;
        expect(ctx.player.sessions.first.log, isNot(contains('audio 1')));
        expect(request, allOf(containsPair('AudioStreamIndex', 2), containsPair('EnableDirectPlay', true)));
        expect(ctx.phase, PlaybackPhase.playing);
      });
    }

    for (final (what, isDirect, choose, told) in <(String, bool, Future<void> Function(Playback), (String, int))>[
      ('sound in the file', true, (sut) => sut.selectAudio(2), ('AudioStreamIndex', 2)),
      ('sound that the server converts', false, (sut) => sut.selectAudio(2), ('AudioStreamIndex', 2)),
      ('subtitles that the app writes', true, (sut) => sut.selectSubtitle(3), ('SubtitleStreamIndex', 3)),
      ('subtitles that the server draws', true, (sut) => sut.selectSubtitle(4), ('SubtitleStreamIndex', 4)),
    ]) {
      test('are told at once where the server keeps them, with $what', () async {
        final ctx = TestContext(isDirect: isDirect);
        await ctx.sut.start(ctx.item);

        await choose(ctx.sut);
        await ctx.sut.stop();
        await ctx.settle();

        expect(ctx.bodies('/Sessions/Playing/Progress').single, containsPair(told.$1, told.$2));
      });
    }

    test('are told once it plays when someone chose them before', () async {
      final ctx = TestContext()..player.holdPrepare = Completer();
      unawaited(ctx.sut.start(ctx.item));
      await ctx.settle();
      unawaited(ctx.sut.selectAudio(2));
      await ctx.settle();
      expect(ctx.bodies('/Sessions/Playing/Progress'), isEmpty);

      ctx.player.holdPrepare!.complete();
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing/Progress').single, containsPair('AudioStreamIndex', 2));
    });

    test('counts only the tracks the player lists, which leaves out what it cannot play', () async {
      final ctx = TestContext(firstAudio: {'Codec': 'truehd'}, secondAudio: {'Codec': 'ac3'})..player.audioCount = 1;

      await ctx.sut.start(ctx.item, tracks: const TrackChoice(audioIndex: 2));

      expect(ctx.player.current.log, contains('audio 0'));
      expect(ctx.player.current.isConverted, isFalse);
    });

    test('has the file repackaged when nobody knows which tracks the player lists', () async {
      final ctx = TestContext()..player.audioCount = 5;
      await ctx.sut.start(ctx.item);

      expect(ctx.player.sessions.first.log, isNot(contains(startsWith('audio'))));
      expect(ctx.player.current.isConverted, isTrue);
    });

    test('plays the file as it is when another track is chosen while it opens', () async {
      final ctx = TestContext()..player.holdPrepare = Completer();
      unawaited(ctx.sut.start(ctx.item));
      await ctx.settle();

      unawaited(ctx.sut.selectAudio(2));
      ctx.player.holdPrepare!.complete();
      await ctx.settle();

      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.player.current.log, contains('audio 1'));
      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('has the file repackaged when the player does not take the track after all', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      ctx.player.canSelectAudio = false;

      await ctx.sut.selectAudio(2);

      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('EnableDirectPlay', false));
    });

    test('has the server convert surround sound of the chosen track for a receiver', () async {
      const capabilities = PlaybackCapabilities(
        containers: ['mkv'],
        video: [VideoSupport(codec: 'h264')],
        audioCodecs: ['aac', 'ac3'],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: ['h264'],
        segmentAudioCodecs: ['aac', 'ac3'],
        surroundCodec: 'ac3',
      );
      final ctx = TestContext(
        isDirect: false,
        capabilities: capabilities,
        firstAudio: const {'Codec': 'dts', 'Channels': 2},
        secondAudio: const {'Codec': 'dts', 'Channels': 6},
      );

      await ctx.sut.start(ctx.item);
      await ctx.sut.selectAudio(2);

      final codecs = ctx
          .bodies('/Items/item1/PlaybackInfo')
          .map(
            (body) =>
                DeviceProfile(body['DeviceProfile']! as Map<String, Object?>).transcodingProfiles.first.audioCodec,
          );
      expect(codecs, ['aac,ac3', 'ac3,aac']);
    });

    test('asks the server for another track when converting', () async {
      final ctx = TestContext(isDirect: false);
      await ctx.sut.start(ctx.item);

      await ctx.sut.selectAudio(2);

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('AudioStreamIndex', 2));
    });

    test('shows text subtitles without touching the video', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute);

      await ctx.sut.selectSubtitle(3);
      expect(ctx.sut.subtitle.value.main.text, 'Hello');
      await ctx.sut.selectSubtitle(null);

      expect(ctx.sut.subtitle.value.isEmpty, isTrue);
      expect(ctx.player.sessions, hasLength(1));
    });

    test('shows two kinds of subtitles together, until the first are turned off', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute);

      await ctx.sut.selectSubtitle(3);
      await ctx.sut.selectSecondSubtitle(5);
      final SubtitleText(:main, :top, :second) = ctx.sut.subtitle.value;
      expect((main.text, top.text, second.text), ('Hello', '', 'Hej'));
      await ctx.sut.selectSubtitle(null);

      expect(ctx.sut.state.value.secondSubtitleIndex, isNull);
      expect(ctx.sut.subtitle.value.isEmpty, isTrue);
    });

    test('never pairs subtitles with ones that are part of the picture', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute);
      await ctx.sut.selectSubtitle(3);

      await ctx.sut.selectSecondSubtitle(4);
      expect(ctx.sut.state.value.secondSubtitleIndex, isNull);
      await ctx.sut.selectSecondSubtitle(5);
      await ctx.sut.selectSubtitle(4);

      expect(ctx.sut.state.value.secondSubtitleIndex, isNull);
    });

    test('keeps the choice when the server numbers its tracks anew', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute);
      await ctx.sut.selectSubtitle(3);
      final source = (ctx.item.json['MediaSources']! as List<Object?>).single! as Map<String, Object?>;
      const added = {'Type': 'Subtitle', 'Index': 0, 'Codec': 'subrip', 'Language': 'fra', 'IsExternal': true};

      ctx.sut.updateItem(
        BaseItemDto({
          ...ctx.item.json,
          'MediaSources': [
            {
              ...source,
              'MediaStreams': [
                added,
                for (final stream in (source['MediaStreams']! as List<Object?>).cast<Map<String, Object?>>())
                  {...stream, 'Index': (stream['Index']! as int) + 1},
              ],
            },
          ],
        }),
      );

      expect(ctx.sut.state.value.subtitleIndex, 4);
      expect(ctx.sut.state.value.audioIndex, 2);
      expect(ctx.sut.state.value.subtitleStreams, hasLength(5));
      expect(ctx.player.sessions, hasLength(1));
    });
  });

  group('subtitles', () {
    test('appear on time, not only when the position is next read', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute - const Duration(milliseconds: 40));
      await ctx.sut.selectSubtitle(3);
      expect(ctx.sut.subtitle.value.isEmpty, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(ctx.sut.subtitle.value.main.text, 'Hello');
      await ctx.advance(const Duration(milliseconds: 20));

      expect(ctx.sut.subtitle.value.main.text, 'Hello', reason: 'the player is a little behind');
    });

    test('wait while paused', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute - const Duration(milliseconds: 40));
      await ctx.sut.selectSubtitle(3);

      await ctx.sut.pause();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(ctx.sut.subtitle.value.isEmpty, isTrue);
    });

    test('move by the offset, which the next video does not inherit', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _minute - const Duration(seconds: 2));
      await ctx.sut.selectSubtitle(3);

      ctx.sut.setSubtitleOffset(const Duration(seconds: 2));
      expect(ctx.sut.subtitle.value.main.text, 'Hello');
      await ctx.sut.start(ctx.item);

      expect(ctx.sut.subtitleOffset.value, Duration.zero);
    });

    test('are moved again the next time, each of the tracks by its own time', () async {
      final store = MemoryStore();
      final ctx = TestContext(shifts: SubtitleShifts(store));
      await ctx.sut.start(ctx.item);
      await ctx.sut.selectSubtitle(3);
      ctx.sut.setSubtitleOffset(const Duration(seconds: 2));

      await ctx.sut.selectSubtitle(5);
      expect(ctx.sut.subtitleOffset.value, Duration.zero);
      ctx.sut.setSubtitleOffset(const Duration(milliseconds: -300));
      await ctx.sut.stop();

      final later = TestContext(shifts: SubtitleShifts(store));
      await later.sut.start(later.item, tracks: const TrackChoice(subtitleIndex: 5));
      expect(later.sut.subtitleOffset.value, const Duration(milliseconds: -300));
      await later.sut.selectSubtitle(3);
      expect(later.sut.subtitleOffset.value, const Duration(seconds: 2));
    });

    test('are asked for again while the server is still digging them up', () async {
      final ctx = TestContext();
      const path = 'GET /Videos/item1/source1/Subtitles/3/0/Stream.js';
      final ready = ctx.server.answers[path];
      var tries = 0;
      ctx.server.answers[path] = () {
        if (++tries < 3) {
          ctx.now = ctx.now.add(const Duration(seconds: 30));
          throw const ServerUnreachable('No answer in time');
        }
        return ready;
      };
      await ctx.sut.start(ctx.item, from: _minute);

      await ctx.sut.selectSubtitle(3);

      expect(ctx.sut.subtitle.value.main.text, 'Hello');
      expect(ctx.notices, isEmpty);
    });

    test('that the server gets out of the file are waited for until they are there, or nobody wants them', () async {
      final ctx = TestContext();
      const path = 'GET /Videos/item1/source1/Subtitles/3/0/Stream.js';
      final ready = ctx.server.answers[path];
      await ctx.sut.start(ctx.item, from: _minute);
      expect(ctx.sut.subtitleWait.value, isNull);

      Future<Completer<Object?>> ask() async {
        final answer = ctx.server.answers[path] = Completer<Object?>();
        unawaited(ctx.sut.selectSubtitle(3));
        await ctx.settle();
        expect(ctx.sut.subtitleWait.value, ctx.now);
        return answer;
      }

      await ask();
      await ctx.sut.selectSubtitle(null);
      expect(ctx.sut.subtitleWait.value, isNull);

      final answer = await ask();
      ctx.now = ctx.now.add(const Duration(seconds: 4));
      expect(ctx.sut.subtitlesWaited, const Duration(seconds: 4));
      answer.complete(ready);
      await ctx.settle();
      expect((ctx.sut.subtitleWait.value, ctx.sut.subtitle.value.main.text), (null, 'Hello'));
    });

    test('are known to others before they have come', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      ctx.server.answers['GET /Videos/item1/source1/Subtitles/3/0/Stream.js'] = Completer<Object?>();

      unawaited(ctx.sut.selectSubtitle(3));
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing/Progress').last, containsPair('SubtitleStreamIndex', 3));
    });

    test('are given up on at once when the server cannot be reached', () async {
      final ctx = TestContext();
      ctx.server.answers['GET /Videos/item1/source1/Subtitles/3/0/Stream.js'] = const ServerUnreachable('');
      await ctx.sut.start(ctx.item, from: _minute);

      await ctx.sut.selectSubtitle(3);
      await ctx.settle();

      expect(ctx.server.to('/Videos/item1/source1/Subtitles/3/0/Stream.js'), hasLength(1));
      expect(ctx.notices, [PlaybackNotice.subtitlesFailed]);
    });
  });

  group('setSpeed', () {
    test('holds for the videos that follow', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);

      await ctx.sut.setSpeed(1.5);
      await ctx.sut.start(ctx.item);
      await ctx.settle();

      expect(ctx.player.sessions.map((session) => session.log.last), ['close', 'speed 1.5']);
      expect(ctx.sut.state.value.speed, 1.5);
    });

    test('is for videos, not for the music between them', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.setSpeed(1.5);

      await ctx.sut.start(BaseItemDto({...ctx.item.json, 'Type': 'Audio', 'MediaType': 'Audio'}));
      await ctx.settle();
      expect(ctx.player.current.log, isNot(contains(startsWith('speed'))));
      await ctx.sut.start(ctx.item);
      await ctx.settle();

      expect(ctx.player.current.log, contains('speed 1.5'));
    });

    test('for audiobooks is another than for videos, and holds for the next file of the book', () async {
      final ctx = TestContext();
      final book = BaseItemDto({...ctx.item.json, 'Type': 'AudioBook', 'MediaType': 'Audio'});
      await ctx.sut.start(ctx.item);
      await ctx.sut.setSpeed(2);

      await ctx.sut.start(book);
      await ctx.settle();
      expect(ctx.sut.state.value.speed, 1);
      expect(ctx.player.current.log, isNot(contains(startsWith('speed'))));
      await ctx.sut.setSpeed(1.5);
      expect(ctx.player.current.log.last, 'speed 1.5');

      await ctx.sut.start(book);
      await ctx.settle();
      expect(ctx.player.current.log, contains('speed 1.5'));
      await ctx.sut.start(ctx.item);

      expect(ctx.sut.state.value.speed, 1);
    });

    test('waits for a paused video to go on', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.pause();

      await ctx.sut.setSpeed(1.5);
      expect(ctx.player.current.log.last, 'pause');
      await ctx.sut.play();

      expect(ctx.player.current.log.last, 'speed 1.5');
    });

    test('goes back to normal when the player refuses', () async {
      final ctx = TestContext()..player.canSetSpeed = false;
      await ctx.sut.start(ctx.item);

      await ctx.sut.setSpeed(1.5);
      await ctx.settle();

      expect(ctx.sut.state.value.speed, 1);
      expect(ctx.notices, [PlaybackNotice.speedRefused]);
    });

    test('has the server draw image subtitles, and removes them again', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);

      await ctx.sut.selectSubtitle(4);
      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('SubtitleStreamIndex', 4));
      await ctx.sut.selectSubtitle(null);

      expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('SubtitleStreamIndex', -1));
    });
  });

  group('stop', () {
    test('closes a player that is still getting ready and stays stopped', () async {
      final ctx = TestContext()..player.holdPrepare = Completer();
      unawaited(ctx.sut.start(ctx.item));
      await ctx.settle();

      await ctx.sut.stop();
      ctx.player.holdPrepare!.complete();
      await ctx.settle();

      expect(ctx.player.current.isClosed, isTrue);
      expect(ctx.player.current.log, isNot(contains('play')));
      expect(ctx.phase, PlaybackPhase.stopped);
      expect(ctx.server.to('/Sessions/Playing'), isEmpty);
    });

    test('reports the position and ends the conversion', () async {
      final ctx = TestContext(isDirect: false);
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      await ctx.sut.stop();
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing/Stopped').single, containsPair('PositionTicks', _minute.inTicks));
      expect(ctx.server.to('/Videos/ActiveEncodings'), hasLength(1));
      expect(ctx.stops, 1);
    });

    group('while the player is slow to close', () {
      late HeldTimers timers;
      late TestContext ctx;
      late Completer<void> hold;
      const conversion = 'DELETE /Videos/ActiveEncodings';
      const report = 'POST /Sessions/Playing/Stopped';
      setUp(() => timers = HeldTimers());

      Future<void> begin({bool isDirect = false, PlaylistRelay? relay}) async {
        ctx = TestContext(isDirect: isDirect, relay: relay);
        await ctx.sut.start(ctx.item);
        await timers.elapse(Duration.zero);
        hold = ctx.player.current.holdClose = Completer();
        ctx.server.requests.clear();
      }

      test(
        'keeps nobody waiting for longer than a few seconds, but opens no other player beside it',
        () => timers.run(() async {
          await begin();
          var isStopped = false;

          unawaited(ctx.sut.stop().whenComplete(() => isStopped = true));
          await timers.elapse(closingLimit - const Duration(milliseconds: 1));
          expect(isStopped, isFalse);
          await timers.elapse(const Duration(milliseconds: 1));

          expect(isStopped, isTrue);
          unawaited(ctx.sut.start(ctx.item));
          await timers.elapse(const Duration(minutes: 1));
          expect(ctx.player.sessions, hasLength(1));
          hold.complete();
          await timers.elapse(Duration.zero);
          expect(ctx.player.sessions, hasLength(2));
          expect(ctx.phase, PlaybackPhase.playing);
        }),
      );

      test(
        'has the place noted at once, and the conversion ended only when nothing reads it any more',
        () => timers.run(() async {
          await begin();

          unawaited(ctx.sut.stop());
          await timers.elapse(const Duration(seconds: 1));
          expect(ctx.server.changes, [report]);
          hold.complete();
          await timers.elapse(const Duration(minutes: 1));

          expect(ctx.server.changes, [report, conversion]);
        }),
      );

      test(
        'ends the conversion once more, because a player that closes late may have asked for more of it',
        () => timers.run(() async {
          await begin();

          unawaited(ctx.sut.stop());
          await timers.elapse(closingLimit);
          expect(ctx.server.changes, [report, conversion]);
          hold.complete();
          await timers.elapse(Duration.zero);

          expect(ctx.server.changes, [report, conversion, conversion]);
        }),
      );

      test(
        'has nothing to end of a file as it is',
        () => timers.run(() async {
          await begin(isDirect: true);

          unawaited(ctx.sut.stop());
          await timers.elapse(closingLimit);
          hold.complete();
          await timers.elapse(Duration.zero);

          expect(ctx.server.changes, [report]);
        }),
      );

      test(
        'first ends what it still reads from this device',
        () => timers.run(() async {
          final log = <String>[];
          final relay = FakeRelay();
          await begin(relay: relay);
          relay.onHangUp = () => log.add(ctx.player.current.log.last);

          unawaited(ctx.sut.stop());
          await timers.elapse(Duration.zero);

          expect(log, ['play']);
          expect(ctx.player.current.log.last, 'close');
          hold.complete();
        }),
      );
    });

    test('ends the conversion of a video that never started, leaving the watch history alone', () async {
      final ctx = TestContext(isDirect: false)..player.holdPrepare = Completer();
      unawaited(ctx.sut.start(ctx.item));
      await ctx.settle();

      await ctx.sut.stop();
      await ctx.settle();

      expect(ctx.server.to('/Videos/ActiveEncodings'), hasLength(1));
      expect(ctx.server.to('/Sessions/Playing/Stopped'), isEmpty);
      expect(ctx.stops, 0);
    });

    test('reports the full length after watching to the end', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item, from: _length - _minute);
      await ctx.advance(const Duration(seconds: 55));

      ctx.player.current.emit(const PlayerEnded());
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.ended);
      expect(ctx.bodies('/Sessions/Playing/Stopped').single, containsPair('PositionTicks', _length.inTicks));
    });
  });

  group('suspend', () {
    test('releases the player and carries on from the same position', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      await ctx.sut.suspend();
      expect(ctx.player.current.isClosed, isTrue);
      expect(ctx.phase, PlaybackPhase.paused);
      await ctx.sut.play();

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.current.log, contains('seek 60'));
      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('does nothing once playback is over', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.sut.stop();

      await ctx.sut.suspend();

      expect(ctx.phase, PlaybackPhase.stopped);
    });
  });

  group('progress', () {
    test('is reported every ten seconds, also while paused', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.advance(const Duration(seconds: 5));
      expect(ctx.bodies('/Sessions/Playing/Progress'), isEmpty);
      await ctx.advance(const Duration(seconds: 5));
      await ctx.sut.pause();
      await ctx.advance(progressReportInterval, isMoving: false);

      expect(ctx.bodies('/Sessions/Playing/Progress').map((body) => body['IsPaused']), [false, true, true]);
    });

    test('never disturbs playback when it fails', () async {
      final ctx = TestContext();
      ctx.server.answers['POST /Sessions/Playing/Progress'] = const ServerUnreachable('');
      await ctx.sut.start(ctx.item);
      await ctx.advance(progressReportInterval);

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.logger.errors, hasLength(1));
    });
  });

  group('reports', () {
    test('say that subtitles are off, which the server otherwise does not remember', () async {
      final ctx = TestContext();
      await ctx.sut.start(ctx.item);
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing').single, containsPair('SubtitleStreamIndex', -1));
    });

    test('list the queue once, until it changes', () async {
      final ctx = TestContext()
        ..queue.replace([
          const BaseItemDto({'Id': 'item1'}),
        ]);
      await ctx.sut.start(ctx.item);
      await ctx.sut.pause();
      await ctx.settle();
      ctx.queue.add([
        const BaseItemDto({'Id': 'item2'}),
      ]);
      await ctx.sut.play();
      await ctx.settle();

      final sent = [...ctx.bodies('/Sessions/Playing'), ...ctx.bodies('/Sessions/Playing/Progress')];
      expect(sent.map((body) => (body['NowPlayingQueue'] as List<Object?>?)?.length), [1, null, 2]);
    });
  });

  group('music', () {
    test('plays from the address for music', () async {
      final ctx = TestContext();

      await ctx.sut.start(BaseItemDto({...ctx.item.json, 'MediaType': 'Audio'}));

      expect(ctx.player.current.uri.path, '/Audio/item1/stream.mov');
    });
  });

  group('a live channel', () {
    const channel = BaseItemDto({'Id': 'item1', 'Type': 'TvChannel', 'MediaType': 'Video'});
    const opened = {
      'Id': 'live1',
      'LiveStreamId': 'tuner1',
      'IsInfiniteStream': true,
      'Container': 'ts',
      'SupportsDirectPlay': false,
      'TranscodingUrl': '/videos/item1/live.m3u8?ApiKey=token',
      'DefaultAudioStreamIndex': 1,
      'DefaultSubtitleStreamIndex': -1,
      'MediaStreams': [
        {'Type': 'Audio', 'Index': 1, 'Codec': 'ac3'},
        {'Type': 'Audio', 'Index': 2, 'Codec': 'ac3'},
      ],
    };
    const info = {
      'PlaySessionId': 'session1',
      'MediaSources': [opened],
    };

    test('is tuned in again however often a decoder gives up on it', () async {
      final ctx = TestContext(playbackInfo: info);
      await ctx.sut.start(channel);

      for (var times = 0; times < 3; times++) {
        await ctx.advance(_minute);
        ctx.player.current.emit(const PlayerFailed('The decoder is gone', isDecoderLost: true));
        await ctx.settle();
      }

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.sessions, hasLength(4));
      expect(ctx.streamCopies, everyElement(isTrue));
    });

    test('shows the tracks found while tuning in, and gives the tuner back', () async {
      final ctx = TestContext(playbackInfo: info);

      await ctx.sut.start(channel);
      expect(ctx.sut.state.value.audioIndex, 1);
      expect(ctx.sut.state.value.audioStreams, hasLength(2));
      expect(ctx.sut.state.value.isLive, isTrue);
      await ctx.sut.stop();
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing').single, containsPair('CanSeek', false));
      expect(ctx.bodies('/Sessions/Playing/Stopped').single, containsPair('LiveStreamId', 'tuner1'));
    });

    test('gives the tuner back when it was left while tuning in', () async {
      final held = Completer<Object?>();
      final ctx = TestContext(playbackInfo: held);
      final started = ctx.sut.start(channel);
      await ctx.settle();

      await ctx.sut.stop();
      held.complete(info);
      await started;
      await ctx.settle();

      expect(ctx.server.to('/LiveStreams/Close').single.uri.queryParameters, {'liveStreamId': 'tuner1'});
      expect(ctx.player.sessions, isEmpty);
    });

    test('gives the tuner back when the device cannot open its player', () async {
      final ctx = TestContext(playbackInfo: info)..player.openFailures = 1;

      await ctx.sut.start(channel);
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.server.to('/LiveStreams/Close').single.uri.queryParameters, {'liveStreamId': 'tuner1'});
    });

    test('cannot be moved through, and starts at now after the app was hidden', () async {
      final ctx = TestContext(playbackInfo: info);
      await ctx.sut.start(channel);
      await ctx.advance(_minute);

      await ctx.sut.seekBy(_minute);
      await ctx.sut.suspend();
      await ctx.sut.play();

      expect(ctx.player.sessions, hasLength(2));
      expect(ctx.player.sessions.expand((session) => session.log).where((entry) => entry.startsWith('seek')), isEmpty);
      expect(ctx.phase, PlaybackPhase.playing);
    });

    test('is opened again when the stream ends', () async {
      final ctx = TestContext(playbackInfo: info);
      await ctx.sut.start(channel);
      await ctx.advance(_minute);

      ctx.player.current.emit(const PlayerEnded());
      await ctx.settle();

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.sessions, hasLength(2));
    });
  });

  group('Subtitles', () {
    SubtitleCue cue(int start, int end, String text) => SubtitleCue(
      start: Duration(seconds: start),
      end: Duration(seconds: end),
      text: text,
    );
    Subtitles newSubtitles() => Subtitles([
      cue(4, 8, 'Later'),
      cue(1, 5, 'First'),
      cue(1, 5, r'{\blur2}First'),
      cue(2, 3, r'{\an8}SIGN'),
      cue(20, 21, r'{\p1}m 0 0 l 100 0{\p0}'),
      for (var i = 0; i < 6; i++) cue(30, 31, '{\\pos(${i * 20},40)}ka$i'),
    ]);

    for (final (second, main, top) in [
      (0, '', ''),
      (1, 'First', ''),
      (2, 'First', 'SIGN'),
      (4, 'First\nLater', ''),
      (5, 'Later', ''),
      (20, '', ''),
      (30, '', ''),
    ]) {
      test('shows the right lines after $second s', () {
        final shown = newSubtitles().at(Duration(seconds: second));
        expect((shown.main.text, shown.top.text), (main, top));
      });
    }

    // The older line is on from 10 s, and seen at the end of each time.
    for (final (why, older, newer, end) in [
      ('a short tail is cut', (10.0, 13.3, 'One'), (13.0, 16.0, 'Two'), 13.0),
      ('two people talk', (10.0, 14.0, 'One'), (13.0, 16.0, 'Two'), 14.0),
      ('the newer line is gone first', (10.0, 13.5, 'One'), (13.0, 13.4, 'Two'), 13.5),
      ('a line would hardly be seen', (10.0, 10.8, 'One'), (10.2, 13.0, 'Two'), 10.8),
      ('one of them is at the top', (10.0, 13.3, r'{\an8}One'), (13.0, 16.0, 'Two'), 13.3),
      ('they only touch', (10.0, 13.0, 'One'), (13.0, 16.0, 'Two'), 13.0),
    ]) {
      test('show a line until $end s when $why', () {
        SubtitleCue cue((double, double, String) times) => SubtitleCue(
          start: Duration(milliseconds: (times.$1 * 1000).round()),
          end: Duration(milliseconds: (times.$2 * 1000).round()),
          text: times.$3,
        );
        final sut = Subtitles([cue(newer), cue(older)]);
        bool isShown(Duration at) => '${sut.at(at).top}\n${sut.at(at).main}'.contains('One');

        final last = Duration(milliseconds: (end * 1000).round());
        expect(isShown(last - const Duration(milliseconds: 1)), isTrue);
        expect(isShown(last), isFalse);
      });
    }

    for (final (second, next) in [(0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 8), (8, 20), (31, null)]) {
      test('know what comes after $second s', () {
        expect(newSubtitles().changeAfter(Duration(seconds: second))?.inSeconds, next);
      });
    }
  });

  group('SubtitleWords', () {
    for (final (raw, plain) in [
      ('Rock &amp; roll&nbsp;&lt;3', 'Rock & roll <3'),
      ('&quot;It&#39;s&quot; caf&#xe9; &unknown;', '"It\'s" café &unknown;'),
      ('Written out: &lt;i&gt;', 'Written out: <i>'),
      (r'{\an7\p1}m 0 0 l 100 0 100 50{\p0}Shape', 'Shape'),
      (r'One\hword', 'One word'),
      ('<i>Hi</i> <font color="red">there</font>', 'Hi there'),
      (r'{\an8}{\i1}Up here', 'Up here'),
      (r'One\NTwo', 'One\nTwo'),
      ('2 < 3 and 4 > 1', '2 < 3 and 4 > 1'),
      ('<i> \n</i>\n Late <b>words \n</b>', 'Late words'),
      ('<i> </i>', ''),
    ]) {
      test('turn "$raw" into "$plain"', () => expect(SubtitleWords.read(raw).text, plain));
    }

    String describe(SubtitleRun run) => [
      run.text,
      if (run.style.isItalic) 'italic',
      if (run.style.isBold) 'bold',
      if (run.style.color case final color?) color.toRadixString(16).padLeft(6, '0'),
    ].join(' ');

    for (final (raw, runs) in [
      ('<i>Far</i> near', ['Far italic', ' near']),
      ('<I>Far <b>and</b></I> near', ['Far  italic', 'and italic bold', ' near']),
      ('<font color="#FFFF00">Ann</font>\n<font color=#00ffff>Bo</font>', ['Ann ffff00', '\n', 'Bo 00ffff']),
      ('<font color="#ffff00">A <font face="Arial">B</font></font> C', ['A  ffff00', 'B ffff00', ' C']),
      ('</font></i>Stray', ['Stray']),
      (r'{\i1}Far{\i0} near', ['Far italic', ' near']),
      (r'{\an8\i1\b700}Far{\r} near', ['Far italic bold', ' near']),
      (r'{\blur2\bord1\iclip(0,0,1,1)}Plain', ['Plain']),
      (r'{\c&H00FFFF&\fs20}Designed', ['Designed']),
    ]) {
      test('keep what "$raw" says about its voices', () {
        expect(SubtitleWords.read(raw).runs.map(describe), runs);
      });
    }

    test('are the same when they look the same', () {
      expect(SubtitleWords.read('<i>Hi</i>'), SubtitleWords.read(r'{\i1}Hi'));
      expect(SubtitleWords.read('<i>Hi</i>'), isNot(SubtitleWords.read('Hi')));
      expect(SubtitleWords.read('Hi <b>you</b>'), isNot(SubtitleWords.read('Hi ')));
    });

    test('of several lines stand under one another', () {
      final joined = SubtitleWords.join([
        SubtitleWords.read('One'),
        SubtitleWords.empty,
        SubtitleWords.read('<i>Two</i>'),
      ]);

      expect(joined.runs.map(describe), ['One', '\nTwo italic']);
    });
  });

  group('a file that the player refused', () {
    const refusal = FakePlayer.refusal;
    late MemoryStore store;
    setUp(() => store = MemoryStore());

    TestContext newEvening({String software = '1'}) => TestContext(refused: RefusedFiles(store, software: software));

    /// How it is played the next evening.
    Future<Delivery> openAgain({String software = '1'}) async {
      final ctx = newEvening(software: software);
      await ctx.sut.start(ctx.item);
      return switch (ctx.bodies('/Items/item1/PlaybackInfo').single) {
        {'EnableDirectPlay': true} => Delivery.original,
        {'AllowVideoStreamCopy': true} => Delivery.repackaged,
        _ => Delivery.converted,
      };
    }

    Future<void> watch(List<String> failures, {Duration length = provenAfter}) async {
      final ctx = newEvening()..player.failures.addAll(failures);
      await ctx.sut.start(ctx.item);
      await ctx.advance(length);
    }

    test('begins the way it played in the end', () async {
      await watch([refusal]);
      expect(await openAgain(), Delivery.repackaged);

      await watch([refusal]);
      expect(await openAgain(), Delivery.converted);
    });

    test('begins the way it played after being refused twice', () async {
      await watch([refusal, refusal]);

      expect(await openAgain(), Delivery.converted);
    });

    test('is tried again with new software', () async {
      await watch([refusal]);

      expect(await openAgain(software: '2'), Delivery.original);
    });

    for (final (name, failures, length) in [
      ('anything else went wrong', ['no answer'], provenAfter),
      ('anything else went wrong after that', [refusal, 'no answer'], provenAfter),
      ('anything else had gone wrong before', ['no answer', refusal], provenAfter),
      ('it did not play for long either', [refusal], provenAfter - const Duration(seconds: 1)),
    ]) {
      test('is not remembered when $name', () async {
        await watch(failures, length: length);

        expect(await openAgain(), Delivery.original);
      });
    }

    test('is forgotten once it plays after all, because someone insisted', () async {
      await watch([refusal]);
      final ctx = newEvening();
      await ctx.sut.start(ctx.item);

      await ctx.sut.selectDelivery(Delivery.original);
      await ctx.advance(provenAfter);

      expect(await openAgain(), Delivery.original);
    });

    test('is one of the last fifty', () {
      final sut = RefusedFiles(store);
      MediaSourceInfo version(int number, {int size = 1}) => MediaSourceInfo({'Id': '$number', 'Size': size});

      for (var number = 0; number <= 50; number++) {
        sut.learn(version(number), Delivery.converted);
      }

      expect(sut.find(version(0)), isNull);
      expect(sut.find(version(1)), Delivery.converted);
      expect(sut.find(version(50)), Delivery.converted);
      expect(sut.find(version(50, size: 2)), isNull, reason: 'another file took its place');
    });
  });

  group('selectDelivery', () {
    Future<TestContext> play({bool isDirect = true}) async {
      final ctx = TestContext(isDirect: isDirect);
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);
      return ctx;
    }

    for (final (delivery, isCopied) in [(Delivery.repackaged, true), (Delivery.converted, false)]) {
      test('has the server make it ${delivery.name}, from the same place', () async {
        final ctx = await play();

        await ctx.sut.selectDelivery(delivery);

        expect(ctx.player.current.isConverted, isTrue);
        expect(ctx.player.current.log, contains('seek 60'));
        expect(ctx.bodies('/Items/item1/PlaybackInfo').last, containsPair('AllowVideoStreamCopy', isCopied));
        expect(ctx.sut.chosenDelivery, delivery);
        expect(ctx.notices, isEmpty);
      });
    }

    test('plays the original file whatever the server says about it', () async {
      final ctx = await play(isDirect: false);
      expect(ctx.player.current.isConverted, isTrue);

      await ctx.sut.selectDelivery(Delivery.original);

      expect(ctx.player.current.uri.path, '/Videos/item1/stream.mov');
      expect(ctx.sut.state.value.method, PlayMethod.directPlay);
    });

    test('goes on as always when it does not play that way, and says so', () async {
      final ctx = await play();
      ctx.player.failures.add('no');

      await ctx.sut.selectDelivery(Delivery.original);

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.sut.chosenDelivery, isNull);
      expect(ctx.notices, [PlaybackNotice.deliveryChanged]);
    });

    test('goes back to what is best', () async {
      final ctx = await play();
      await ctx.sut.selectDelivery(Delivery.converted);

      await ctx.sut.selectDelivery(null);

      expect(ctx.player.current.isConverted, isFalse);
      expect(ctx.sut.chosenDelivery, isNull);
    });

    test('holds for this video only', () async {
      final ctx = await play();
      await ctx.sut.selectDelivery(Delivery.converted);

      await ctx.sut.start(ctx.item);

      expect(ctx.player.current.isConverted, isFalse);
    });

    test('gives way to a quality, which the original file does not have', () async {
      final ctx = await play(isDirect: false);
      await ctx.sut.selectDelivery(Delivery.original);

      await ctx.sut.setMaxBitrate(4000000);

      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.sut.chosenDelivery, isNull);
    });

    test('gives way to what gets through when the line is too slow for the original file', () async {
      const refusal = {'MediaSources': <Object>[], 'ErrorCode': 'NoCompatibleStream'};
      final direct = TestContext().server.answers['POST /Items/item1/PlaybackInfo']! as Map<String, Object?>;
      final source = (direct['MediaSources']! as List<Object?>).single! as Map<String, Object?>;
      final converted = {
        ...direct,
        'MediaSources': [
          {...source, 'SupportsDirectPlay': false},
        ],
      };
      final ctx = TestContext(playbackInfo: Sequence([direct, direct, converted, refusal, direct]));
      await ctx.sut.start(ctx.item);
      await ctx.sut.selectDelivery(Delivery.original);

      await ctx.advance(stallLimit, isMoving: false);
      expect(ctx.player.current.isConverted, isTrue);
      expect(ctx.sut.chosenDelivery, isNull);
      expect(ctx.notices, [PlaybackNotice.qualityLowered]);

      await ctx.advance(stallLimit, isMoving: false);
      expect(ctx.player.current.isConverted, isFalse, reason: 'the server makes nothing smaller');
      expect(ctx.sut.chosenDelivery, Delivery.original);
    });

    test('keeps the pale colours of a file that someone wants as it is', () async {
      final ctx = TestContext(
        ranges: ShownRanges(MemoryStore(), software: '1'),
        video: const {'Codec': 'h264', 'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'},
      );
      ctx.player.shown = _sdr;
      await ctx.sut.start(ctx.item);

      await ctx.sut.selectDelivery(Delivery.original);
      for (var second = 0; second < 5; second++) {
        await ctx.advance(const Duration(seconds: 1));
      }

      expect(ctx.player.current.isConverted, isFalse);
    });
  });

  group('mapDeviceProfile', () {
    test('converts into the segments and limits the device can play', () {
      final profile = mapDeviceProfile(testCapabilities, maxBitrate: 8000000);

      expect(profile.transcodingProfiles.map((profile) => profile.container), ['ts', 'ts']);
      expect(profile.directPlayProfiles.map((profile) => profile.container), ['mkv,mp4', 'mp3,flac,m4a,m4b,aac']);
      expect(profile.maxStreamingBitrate, 8000000);
      expect(
        profile.codecProfiles.first.conditions.map((condition) => '${condition.property!.value} ${condition.value}'),
        containsAll(['VideoLevel 51', 'VideoRangeType SDR', 'VideoBitDepth 8']),
      );
      expect(profile.containerProfiles, isEmpty);
    });

    String describe(ProfileCondition condition) => '${condition.property!.value} ${condition.value}';

    test('refuses files with more tracks than the device can handle', () {
      const capabilities = PlaybackCapabilities(
        containers: ['mkv'],
        video: [],
        audioCodecs: [],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: [],
        segmentAudioCodecs: ['aac'],
        maxStreams: 32,
      );

      final profile = mapDeviceProfile(capabilities, maxBitrate: 8000000);

      expect(profile.containerProfiles.single.conditions.map(describe), ['NumStreams 32']);
    });

    PlaybackCapabilities capable(VideoSupport video) => PlaybackCapabilities(
      containers: const ['mkv', 'mp4', 'ts', 'm2ts'],
      video: [video],
      audioCodecs: const ['aac'],
      segmentFormat: SegmentFormat.ts,
      segmentVideoCodecs: const ['hevc'],
      segmentAudioCodecs: const ['aac'],
    );
    List<CodecProfile> videoRules(VideoSupport video, {MediaStream? played}) => [
      ...mapDeviceProfile(
        capable(video),
        maxBitrate: 8000000,
        video: played,
      ).codecProfiles.where((rule) => rule.type == CodecType.video),
    ];

    test('asks for repackaged video without what only plays from a file', () {
      const video = VideoSupport(
        codec: 'hevc',
        ranges: [VideoRangeType.sdr, VideoRangeType.hdr10],
        rangesInFiles: [VideoRangeType.doviWithEL],
      );

      final rules = videoRules(video);

      expect(rules.map((rule) => rule.container), ['mkv,mp4', 'ts,mpegts,m2ts']);
      expect(rules.first.conditions.map(describe), contains('VideoRangeType SDR|HDR10|DOVIWithEL'));
      expect(rules.last.conditions.map(describe), contains('VideoRangeType SDR|HDR10'));
    });

    test('has files repackaged whose name for the codec the player does not know', () {
      final rule = videoRules(const VideoSupport(codec: 'hevc', refusedTags: ['dvh1', 'dvhe'])).single;

      final tags = rule.conditions.where((condition) => condition.property == ProfileConditionValue.videoCodecTag);
      expect(tags.map((condition) => (condition.condition, condition.value)), [
        (ProfileConditionType.notEquals, 'dvh1'),
        (ProfileConditionType.notEquals, 'dvhe'),
      ]);
    });

    test('has files converted that are refused by name, only where they are', () {
      const video = VideoSupport(
        codec: 'mpeg4',
        refusedTagsIn: {
          'avi': ['XVID'],
        },
      );

      final [all, inAvi] = videoRules(video);

      expect(all.conditions.map(describe), isNot(contains('VideoCodecTag XVID')));
      expect((inAvi.codec, inAvi.container), ('mpeg4', 'avi'));
      expect(inAvi.conditions.map(describe), ['VideoCodecTag XVID']);
    });

    test('takes some kinds of file only with the codecs that play in them', () {
      const capabilities = PlaybackCapabilities(
        containers: ['mkv'],
        codecsIn: {
          'asf': ['vc1'],
        },
        video: [
          VideoSupport(codec: 'h264'),
          VideoSupport(codec: 'vc1'),
        ],
        audioCodecs: ['aac'],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: ['h264'],
        segmentAudioCodecs: ['aac'],
      );

      final files = mapDeviceProfile(capabilities, maxBitrate: 8000000).directPlayProfiles;

      expect(files.map((file) => (file.container, file.videoCodec)).take(2), [('mkv', 'h264,vc1'), ('asf', 'vc1')]);
    });

    test('limits how many pictures a second by the size of the video', () {
      const video = VideoSupport(codec: 'hevc', rates: [(above: 0, perSecond: 120), (above: 1920, perSecond: 60)]);

      final [_, small, large] = videoRules(video, played: MediaStream.of(codec: 'hevc'));

      expect(small.applyConditions.map(describe), ['Width 1']);
      expect(small.conditions.map(describe), ['VideoFramerate 121']);
      expect(large.applyConditions.map(describe), ['Width 1921']);
      expect(large.conditions.map(describe), ['VideoFramerate 61']);
    });

    test('has variants of a codec converted that the device does not know', () {
      final rule = videoRules(const VideoSupport(codec: 'hevc', profiles: ['Main', 'Main 10'])).single;
      final free = videoRules(const VideoSupport(codec: 'hevc')).single;

      expect(rule.conditions.map(describe), contains('VideoProfile Main|Main 10'));
      expect(
        free.conditions.map((condition) => condition.property),
        isNot(contains(ProfileConditionValue.videoProfile)),
      );
    });

    // The server takes the lowest limit of all codecs it may send, whatever it then sends.
    group('limits the pictures a second', () {
      const slowH264 = PlaybackCapabilities(
        containers: ['mkv'],
        video: [
          VideoSupport(codec: 'h264', rates: [(above: 0, perSecond: 30)]),
          VideoSupport(
            codec: 'hevc',
            maxBitDepth: 10,
            maxLevel: 153,
            ranges: [VideoRangeType.sdr, VideoRangeType.hdr10],
            rangesInFiles: [VideoRangeType.doviWithEL],
            profiles: ['Main', 'Main 10'],
            rates: [(above: 0, perSecond: 60)],
          ),
        ],
        audioCodecs: ['aac'],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: ['h264', 'hevc'],
        segmentAudioCodecs: ['aac'],
      );
      MediaStream film({
        String codec = 'hevc',
        int width = 3840,
        int bitDepth = 10,
        double level = 153,
        double frameRate = 60,
        String profile = 'Main 10',
        VideoRangeType range = VideoRangeType.hdr10,
      }) => MediaStream.of(
        type: MediaStreamType.video,
        codec: codec,
        width: width,
        height: 2160,
        bitDepth: bitDepth,
        level: level,
        profile: profile,
        referenceFrameRate: frameRate,
        videoRangeType: range,
      );
      List<String?> limited(MediaStream? video, {bool isConverted = false}) => [
        for (final rule in mapDeviceProfile(
          slowH264,
          maxBitrate: 8000000,
          video: video,
          isConverted: isConverted,
        ).codecProfiles)
          if (rule.conditions.any((condition) => condition.property == ProfileConditionValue.videoFramerate))
            rule.codec,
      ];

      for (final (name, video, codecs) in [
        ('of what plays as it is', film(), ['hevc']),
        ('of what plays from a file', film(range: VideoRangeType.doviWithEL), ['hevc']),
        ('of a video that says little about itself', MediaStream.of(codec: 'hevc'), ['hevc']),
        ('of a codec the device does not know', film(codec: 'vvc'), ['h264']),
        ('of colours the device does not show', film(range: VideoRangeType.dovi), ['h264', 'hevc']),
        ('of what is too large', film(width: 7680), ['h264', 'hevc']),
        ('of what is too deep', film(bitDepth: 12), ['h264', 'hevc']),
        ('of what is too demanding', film(level: 183), ['h264', 'hevc']),
        ('of what is too fast', film(frameRate: 120), ['h264', 'hevc']),
        ('of another variant', film(profile: 'Rext'), ['h264', 'hevc']),
      ]) {
        test('$name to ${codecs.join(' and ')}', () => expect(limited(video), codecs));
      }

      test(
        'to what the server makes when it has to convert',
        () => expect(limited(film(), isConverted: true), ['h264']),
      );

      test('not at all for a channel nobody knows yet', () => expect(limited(null), isEmpty));
    });

    test('puts what someone prefers first, and leaves out what the device cannot play', () {
      const choices = ConversionChoices(videoCodec: 'av1', audioCodec: 'ac3', maxAudioChannels: 2, maxWidth: 1280);
      const capabilities = PlaybackCapabilities(
        containers: ['mkv'],
        video: [VideoSupport(codec: 'h264')],
        audioCodecs: ['aac'],
        segmentFormat: SegmentFormat.ts,
        segmentVideoCodecs: ['h264', 'hevc'],
        segmentAudioCodecs: ['aac', 'ac3'],
      );

      final profile = mapDeviceProfile(capabilities, maxBitrate: 8000000, choices: choices);

      final converted = profile.transcodingProfiles.first;
      expect((converted.videoCodec, converted.audioCodec), ('h264,hevc', 'ac3,aac'));
      expect(converted.maxAudioChannels, '2');
      expect(converted.conditions.map(describe), ['Width 1280']);
      expect(profile.codecProfiles.first.conditions.map(describe), contains('Width 3840'));
    });

    test('converts wide files too when the limit holds for all', () {
      const choices = ConversionChoices(maxWidth: 1280, isWidthForAll: true);

      final profile = mapDeviceProfile(testCapabilities, maxBitrate: 8000000, choices: choices);

      expect(profile.codecProfiles.first.conditions.map(describe), contains('Width 1280'));
    });

    for (final (drawnIn, delivered, isDrawn) in [
      (DrawnInSubtitles.pictures, ['vtt', 'ass', 'ssa', 'pgssub', 'hdmv_pgs_subtitle'], ['dvdsub']),
      (DrawnInSubtitles.styled, ['vtt', 'pgssub', 'hdmv_pgs_subtitle'], ['dvdsub', 'ass']),
      (DrawnInSubtitles.all, isEmpty, ['dvdsub', 'pgssub', 'ass', 'subrip']),
    ]) {
      test('has the server draw ${drawnIn.name} subtitles', () {
        final subtitles = mapDeviceProfile(
          testCapabilities,
          maxBitrate: 8000000,
          choices: ConversionChoices(drawnIn: drawnIn),
        ).subtitleProfiles;

        final outside = subtitles.where((subtitle) => subtitle.method == SubtitleDeliveryMethod.external);
        final inside = subtitles.where((subtitle) => subtitle.method == SubtitleDeliveryMethod.encode);
        expect(outside.map((subtitle) => subtitle.format), delivered);
        expect(inside.map((subtitle) => subtitle.format), containsAll(isDrawn));
        expect(inside.map((subtitle) => subtitle.format).contains('ass'), drawnIn != DrawnInSubtitles.pictures);
      });
    }
  });
}
