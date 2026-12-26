import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_line.dart';
import 'fake_time.dart';
import 'fakes.dart';
import 'growing_session_test.dart' show FakeRelay;
import 'playback_test.dart' show testCapabilities;

const _length = Duration(minutes: 20);
const _second = Duration(seconds: 1);

Map<String, Object?> _film(String id) => {
  'Id': id,
  'Name': 'Film $id',
  'Type': 'Movie',
  'RunTimeTicks': _length.inTicks,
  'MediaSources': [
    {
      'Id': id,
      'Container': 'mkv',
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'SupportsTranscoding': true,
      'TranscodingUrl': '/videos/$id/master.m3u8',
      'MediaStreams': <Object>[],
    },
  ],
};

const _broadcast = [
  {'Id': 't', 'IsInfiniteStream': true, 'SupportsTranscoding': true, 'TranscodingUrl': '/videos/t/master.m3u8'},
];
const _channel = {'Id': 't', 'Type': 'TvChannel', 'MediaType': 'Video', 'MediaSources': _broadcast};

/// A player whose clock runs, and which takes its time.
class _ClockPlayer implements VideoPlayer {
  _ClockPlayer(this._time);

  final FakeTime _time;
  final sessions = <_ClockSession>[];
  Duration openTime = Duration.zero;
  Duration seekTime = Duration.zero;
  Duration startTime = Duration.zero;

  /// How far off seeking lands.
  Duration landing = Duration.zero;
  bool isBroken = false;

  _ClockSession get current => sessions.last;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    await _wait(openTime);
    if (isBroken) {
      throw const PlayerException('broken');
    }

    sessions.add(_ClockSession(this));
    return current;
  }

  @override
  void setPictureShape(PictureShape shape) {}

  @override
  void rest() {}

  @override
  void expect(NextSong? next) {}

  Future<void> _wait(Duration duration) async => duration > Duration.zero ? await Future<void>.delayed(duration) : null;
}

class _ClockSession implements PlayerSession {
  _ClockSession(this._player);

  final _ClockPlayer _player;
  final _events = StreamController<PlayerEvent>.broadcast(sync: true);
  final log = <String>[];
  Duration _base = Duration.zero;
  DateTime? _since;

  bool get isPlaying => _since != null;

  Duration get position => _base + (_since == null ? Duration.zero : _player._time.now().difference(_since!));

  /// The picture stands still although it should not.
  void freeze() {
    _base = position;
    _since = null;
  }

  void thaw() => _since = _player._time.now();

  void end() => _events.add(const PlayerEnded());

  void interrupt({bool isBrief = false}) {
    freeze();
    _events.add(PlayerInterrupted(isBrief: isBrief));
  }

  void release() => _events.add(const PlayerReleased());

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) async {}

  @override
  Future<void> play() async {
    log.add('play');
    await _player._wait(_player.startTime);
    _since ??= _player._time.now();
  }

  @override
  Future<void> pause() async {
    log.add('pause');
    freeze();
  }

  @override
  Future<void> seek(Duration target) async {
    log.add('seek ${target.inMilliseconds}');
    final wasPlaying = isPlaying;
    freeze();
    await _player._wait(_player.seekTime);
    _base = target + _player.landing;
    if (wasPlaying) {
      thaw();
    }
  }

  @override
  Future<List<InnerTrack>> listSubtitles() async => const [];

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) => const Stream.empty();

  @override
  Future<bool> selectAudio(int? Function(int count) find) async => true;

  @override
  Future<bool> setSpeed(double speed) async => true;

  @override
  Future<ShownRange?> getShownRange() async => null;

  @override
  Future<PictureWork?> getPictureWork() async => null;

  @override
  Future<Arrival> getArrival() async => const Arrival();

  @override
  Future<void> setBitrate(int bitrate) async {}

  @override
  Future<Duration> getPosition() async => position;

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> close() async => freeze();
}

class _Context {
  _Context(this.time, {String access = 'CreateAndJoinGroups'}) {
    for (final id in ['a', 'b', 'c']) {
      server.answers['GET /Items/$id'] = _film(id);
      server.answers['POST /Items/$id/PlaybackInfo'] = {'PlaySessionId': id, 'MediaSources': _film(id)['MediaSources']};
    }
    server.answers['GET /Items/t'] = _channel;
    server.answers['POST /Items/t/PlaybackInfo'] = {'PlaySessionId': 't', 'MediaSources': _broadcast};
    server.answers['GET /Items'] = {
      'Items': [_film('c'), _film('a'), _film('b'), _channel],
    };
    server.answers['GET /GetUtcTime'] = () => {
      'RequestReceptionTime': serverNow.toIso8601String(),
      'ResponseTransmissionTime': serverNow.toIso8601String(),
    };
    server.answers['GET /Users/Me'] = {
      'Id': 'u1',
      'Policy': {'SyncPlayAccess': access},
    };
    for (final request in _requests) {
      server.answers['POST /SyncPlay/$request'] = 204;
    }
    final client = server.client();
    final library = Library(client: client, logger: logger);
    final queue = PlayQueue();
    final device = DevicePreferences(MemoryStore());
    profile = Profile(client: client, logger: logger);
    player = QueuePlayer(
      queue: queue,
      library: library,
      extras: VideoExtras(client: client, logger: logger),
      profile: profile,
      connection: Connection(client: client, device: device, logger: logger, now: time.now),
      device: device,
      person: PersonPreferences(MemoryStore(), 'p'),
      logger: logger,
      now: time.now,
      playback: Playback(
        client: client,
        player: this.device,
        planner: PlaybackPlanner(client: client, findCapabilities: () => testCapabilities),
        reporter: PlaybackReporter(client: client, logger: logger, queue: queue),
        files: FakeFiles(const {}),
        logger: logger,
        relay: relay,
        now: time.now,
      ),
    );
    sut = SyncPlay(
      client: client,
      events: line.events(client),
      player: player,
      library: library,
      profile: profile,
      settings: settings,
      steady: () => time.now().difference(DateTime.utc(2026)) - slept,
      logger: logger,
    );
    sut.notices.listen((notice) => notices.add(notice.kind));
  }

  static const _requests = [
    'New', 'Join', 'Leave', 'SetNewQueue', 'Queue', 'SetPlaylistItem', 'RemoveFromPlaylist', 'MovePlaylistItem', //
    'NextItem',
    'SetRepeatMode',
    'SetShuffleMode',
    'Pause',
    'Unpause',
    'Seek',
    'Buffering',
    'Ready',
    'SetIgnoreWait',
    'Ping',
  ];

  final FakeTime time;
  final server = FakeServer({
    'POST /Sessions/Playing': 204,
    'POST /Sessions/Playing/Progress': 204,
    'POST /Sessions/Playing/Stopped': 204,
    'GET /DisplayPreferences/usersettings': <String, Object?>{},
  });
  final line = FakeLine();
  final logger = MemoryLogger();
  final settings = GroupSettings(MemoryStore());
  late final device = _ClockPlayer(time);

  /// Of a channel, two minutes have come in.
  final relay = FakeRelay()..seconds = List.filled(40, 3);
  final notices = <GroupNoticeKind>[];
  late final Profile profile;
  late final QueuePlayer player;
  late final SyncPlay sut;
  int _updates = 0;
  Timer? _ticker;

  /// How long the clock that only counts up has stood still.
  Duration slept = Duration.zero;

  /// The server's clock is an hour ahead of ours.
  DateTime get serverNow => time.now().add(const Duration(hours: 1));

  Duration get position => device.current.position;

  bool get isPlaying => device.current.isPlaying;

  /// What the group was told, without the pings.
  List<String> get asked => [
    for (final request in server.requests)
      if (request.uri.path.startsWith('/SyncPlay/') && !request.uri.path.endsWith('Ping'))
        if (request.method == 'POST') request.uri.path.split('/').last,
  ];

  Map<String, Object?> lastTo(String request) => server.to('/SyncPlay/$request').last.body! as Map<String, Object?>;

  Future<void> start() async {
    sut.start();
    line.open();
    await profile.load();
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) => player.isIdle ? null : unawaited(player.tick()));
    await time.settle();
  }

  void stop() {
    _ticker?.cancel();
    sut.stop();
    line.drop();
  }

  Future<void> update(String type, Object? data, {String group = 'g1'}) async {
    line.emit(SessionMessageType.syncPlayGroupUpdate, {'GroupId': group, 'Type': type, 'Data': data});
    await time.settle();
  }

  /// Goes in the way the server lets someone in.
  Future<void> enter({String state = 'Waiting'}) async {
    final entering = sut.join('g1');
    await time.settle();
    await welcome(state: state);
    await entering;
  }

  Future<void> welcome({String state = 'Waiting'}) => update('GroupJoined', {
    'GroupId': 'g1',
    'GroupName': 'Friends',
    'State': state,
    'Participants': ['Ada', 'Zed'],
    'LastUpdatedAt': serverNow.toIso8601String(),
  });

  Future<void> queue(
    List<String> entries, {
    int index = 0,
    String reason = 'NewPlaylist',
    Duration from = Duration.zero,
    int? stamp,
  }) => update('PlayQueue', {
    'Reason': reason,
    'LastUpdate': DateTime.utc(2030, 1, 1, 0, stamp ?? ++_updates).toIso8601String(),
    'Playlist': [
      for (final entry in entries) {'ItemId': entry[0], 'PlaylistItemId': entry},
    ],
    'PlayingItemIndex': index,
    'StartPositionTicks': from.inTicks,
    'ShuffleMode': 'Sorted',
    'RepeatMode': 'RepeatNone',
  });

  Future<void> command(
    String name, {
    Duration position = Duration.zero,
    Duration ahead = Duration.zero,
    String entry = 'a1',
    String group = 'g1',
  }) async {
    line.emit(SessionMessageType.syncPlayCommand, {
      'GroupId': group,
      'PlaylistItemId': entry,
      'When': serverNow.add(ahead).toIso8601String(),
      'PositionTicks': position.inTicks,
      'Command': name,
      'EmittedAt': serverNow.toIso8601String(),
    });
    await time.settle();
  }

  /// In a group that plays the first of two films, both of them opened and started on time.
  Future<void> watch({Duration from = Duration.zero}) async {
    await enter();
    await queue(['a1', 'b1'], from: from);
    await time.pass(_second);
    await command('Unpause', position: from, ahead: _second);
    await time.pass(_second);
  }
}

void main() {
  void check(String description, Future<void> Function(_Context ctx) body, {String access = 'CreateAndJoinGroups'}) =>
      test(description, () async {
        final time = FakeTime();
        await time.run(() async {
          final ctx = _Context(time, access: access);
          await ctx.start();
          await body(ctx);
          ctx.stop();
        });
      });

  group('the clock', () {
    ServerClock newClock(FakeTime time, List<Duration> delays, {Duration Function()? steady}) {
      final server = FakeServer();
      server.answers['GET /GetUtcTime'] = null;
      return ServerClock(
        client: _SlowServer(time, delays).client,
        steady: steady ?? () => time.now().difference(DateTime.utc(2026)),
      );
    }

    test('goes by the quickest answer', () async {
      final time = FakeTime();
      await time.run(() async {
        final sut = newClock(time, [_second, const Duration(milliseconds: 40), _second]);

        final started = sut.start();
        await time.pass(const Duration(seconds: 3));
        await started;

        expect(
          sut.now.difference(time.now().add(const Duration(hours: 1))).abs(),
          lessThan(const Duration(milliseconds: 21)),
        );
        expect(sut.ping, const Duration(milliseconds: 20));
      });
    });

    test('forgets what it measured before the device slept', () async {
      final time = FakeTime();
      await time.run(() async {
        var slept = Duration.zero;
        final sut = newClock(time, [
          const Duration(milliseconds: 10),
          const Duration(milliseconds: 10),
          const Duration(milliseconds: 10),
          const Duration(milliseconds: 100),
        ], steady: () => time.now().difference(DateTime.utc(2026)) - slept);
        final started = sut.start();
        await time.pass(_second);
        await started;

        await time.pass(const Duration(hours: 2));
        slept = const Duration(hours: 2);
        final again = sut.start();
        await time.pass(_second);
        await again;

        expect(
          sut.now.difference(time.now().add(const Duration(hours: 1))).abs(),
          lessThan(const Duration(milliseconds: 60)),
        );
      });
    });
  });

  group('entering', () {
    check('measures the clock first, and then puts the group in charge', (ctx) async {
      await ctx.enter();

      final order = [for (final request in ctx.server.requests) request.uri.path];
      expect(order.lastIndexOf('/GetUtcTime'), lessThan(order.indexOf('/SyncPlay/Join')));
      expect(ctx.sut.group.value!.members, ['Ada', 'Zed']);
      expect(ctx.player.director, ctx.sut);
      expect(ctx.notices, [GroupNoticeKind.joined]);
    });

    for (final (type, notice) in [
      ('GroupDoesNotExist', GroupNoticeKind.over),
      ('LibraryAccessDenied', GroupNoticeKind.notAllowed),
    ]) {
      check('$type says why not, and leaves the player alone', (ctx) async {
        final entering = ctx.sut.join('g1');
        await ctx.time.settle();
        await ctx.update(type, '', group: '00000000000000000000000000000000');
        await entering;

        expect(ctx.notices, [notice]);
        expect(ctx.sut.group.value, isNull);
        expect(ctx.player.director, isNull);
      });
    }

    check('gives up without an answer, and takes back the wish', (ctx) async {
      final entering = ctx.sut.join('g1');
      await ctx.time.pass(groupAnswerLimit);
      await entering;

      expect(ctx.asked, ['Join', 'Leave']);
      expect(ctx.notices, [GroupNoticeKind.failed]);
    });

    check('is over when someone else takes over the TV halfway', (ctx) async {
      final entering = ctx.sut.join('g1');
      ctx.sut.stop();
      await entering;

      expect(ctx.asked, isEmpty);
      expect(ctx.notices, isEmpty);
      expect(ctx.sut.isEntering.value, isFalse);
    });

    check('is refused to those who may not', (ctx) async {
      ctx.server.answers['POST /SyncPlay/Join'] = 403;

      await ctx.sut.join('g1');

      expect(ctx.notices, [GroupNoticeKind.notAllowed]);
      expect(ctx.sut.isEntering.value, isFalse);
    });

    check('says so when the server is in trouble', (ctx) async {
      ctx.server.answers['POST /SyncPlay/Join'] = 500;

      await ctx.sut.join('g1');

      expect(ctx.notices, [GroupNoticeKind.failed]);
      expect(ctx.sut.isEntering.value, isFalse);
    });

    check('a new group starts with what plays here, without opening it again', (ctx) async {
      await ctx.player.playAll(
        [BaseItemDto(_film('b')), BaseItemDto(_film('a'))],
        start: 1,
        from: const Duration(minutes: 2),
      );
      ctx.server.answers['POST /SyncPlay/New'] = {'GroupId': 'g1'};

      final entering = ctx.sut.create('Friends');
      await ctx.time.settle();
      await ctx.welcome(state: 'Idle');
      await entering;
      await ctx.command('Stop', entry: '00000000000000000000000000000000');
      expect(ctx.lastTo('SetNewQueue'), {
        'PlayingQueue': ['b', 'a'],
        'PlayingItemPosition': 1,
        'StartPositionTicks': const Duration(minutes: 2).inTicks,
      });

      await ctx.queue(['b1', 'a1'], index: 1, from: const Duration(minutes: 2));

      expect(ctx.device.sessions, hasLength(1));
      expect(ctx.isPlaying, isFalse);
      expect(ctx.lastTo('Ready'), containsPair('PlaylistItemId', 'a1'));
    });

    check('a new group gets the channel that is on here as it is now', (ctx) async {
      ctx.server.answers['POST /SyncPlay/New'] = {'GroupId': 'g1'};
      await ctx.player.playAll([const BaseItemDto(_channel)]);
      await ctx.time.pass(const Duration(minutes: 30));

      final entering = ctx.sut.create('Friends');
      await ctx.time.settle();
      await ctx.welcome(state: 'Idle');
      await entering;

      expect(ctx.lastTo('SetNewQueue'), containsPair('StartPositionTicks', 0));
    });

    for (final (access, canJoin, canCreate) in [
      ('CreateAndJoinGroups', true, true),
      ('JoinGroups', true, false),
      ('None', false, false),
    ]) {
      check(
        'with $access ${canJoin ? 'may' : 'may not'} join and ${canCreate ? 'may' : 'may not'} create',
        access: access,
        (ctx) async {
          expect((ctx.sut.canJoin, ctx.sut.canCreate), (canJoin, canCreate));
        },
      );
    }
  });

  group('the queue of the group', () {
    check('opens where the group is, waits there, and says that it is ready', (ctx) async {
      await ctx.enter();
      await ctx.queue(['a1', 'b1', 'a2'], index: 1, from: const Duration(minutes: 1));

      expect(ctx.player.playback.state.value.item!.id, 'b');
      expect(ctx.position, const Duration(minutes: 1));
      expect(ctx.isPlaying, isFalse);
      expect(ctx.lastTo('Ready'), allOf(containsPair('PlaylistItemId', 'b1'), containsPair('IsPlaying', false)));
      expect(ctx.player.queue.state.value.after!.id, 'a2');
      expect(ctx.player.queue.state.value.after!.item.name, 'Film a');
    });

    check('is opened only once it is known what it is', (ctx) async {
      final details = Completer<Object?>();
      ctx.server.answers['GET /Items'] = details;
      final shown = <BaseItemKind?>{};
      ctx.player.state.listen((state) => state.phase == QueuePhase.idle ? null : shown.add(state.item?.type));

      await ctx.enter();
      await ctx.queue(['a1']);
      expect(ctx.player.isIdle, isTrue);
      await ctx.queue(['a1', 'b1'], reason: 'Queue');
      details.complete({
        'Items': [_film('a'), _film('b')],
      });
      await ctx.time.settle();

      expect(shown, {BaseItemKind.movie});
      expect(ctx.lastTo('Ready'), containsPair('PlaylistItemId', 'a1'));
    });

    check('is opened all the same when nobody can say what it is', (ctx) async {
      ctx.server.answers['GET /Items'] = 500;

      await ctx.enter();
      await ctx.queue(['a1']);

      expect(ctx.player.playback.state.value.item!.id, 'a');
    });

    check('is not replaced by an older one', (ctx) async {
      await ctx.enter();
      await ctx.queue(['b1'], stamp: 9);

      await ctx.queue(['a1'], stamp: 8);

      expect(ctx.player.queue.state.value.current!.id, 'b1');
    });

    check('a correction with the same time asks for a sign of life', (ctx) async {
      await ctx.watch();
      final readies = ctx.asked.where((request) => request == 'Ready').length;

      await ctx.queue(['a1', 'b1'], reason: 'SetCurrentItem', from: const Duration(minutes: 3), stamp: 1);

      expect(ctx.device.sessions, hasLength(1));
      expect(ctx.position, const Duration(minutes: 3));
      expect(ctx.asked.where((request) => request == 'Ready').length, readies + 1);
    });

    check('the same film a second time is a new start', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 5));

      await ctx.queue(['a1', 'a2'], index: 1, reason: 'NextItem');

      expect(ctx.position, Duration.zero);
      expect(ctx.lastTo('Ready'), containsPair('PlaylistItemId', 'a2'));
    });

    check('changes around what plays leave it alone', (ctx) async {
      await ctx.watch();
      final log = [...ctx.device.current.log];

      await ctx.queue(['a1', 'c1', 'b1'], reason: 'QueueNext');

      expect(ctx.device.current.log, log);
      expect(ctx.player.queue.state.value.after!.id, 'c1');
    });

    check('goes on with the next one when the one playing is removed', (ctx) async {
      await ctx.watch();

      await ctx.queue(['b1'], reason: 'RemoveItems');

      expect(ctx.player.playback.state.value.item!.id, 'b');
      expect(ctx.lastTo('Ready'), containsPair('PlaylistItemId', 'b1'));
    });

    check('stops when nothing is left, and stays', (ctx) async {
      await ctx.watch();

      await ctx.queue([], index: -1, reason: 'RemoveItems');

      expect(ctx.player.isIdle, isTrue);
      expect(ctx.sut.group.value, isNotNull);
      expect(ctx.sut.isAside.value, isFalse);
    });
  });

  group('orders', () {
    check('start at the moment the group set, by the clock of the server', (ctx) async {
      ctx.device.startTime = Duration.zero;
      await ctx.enter();
      await ctx.queue(['a1']);

      await ctx.command('Unpause', ahead: const Duration(milliseconds: 700));
      await ctx.time.pass(const Duration(milliseconds: 690));
      expect(ctx.isPlaying, isFalse);

      await ctx.time.pass(const Duration(milliseconds: 1010));
      expect(ctx.position, _second);
    });

    check('start sooner on a device that is slow to start, once that is known', (ctx) async {
      ctx.device.startTime = const Duration(milliseconds: 400);
      await ctx.watch();
      await ctx.time.pass(const Duration(seconds: 3));

      for (var i = 0; i < 6; i++) {
        await ctx.command('Pause', position: const Duration(minutes: 1));
        await ctx.time.pass(_second);
        await ctx.command('Unpause', position: const Duration(minutes: 1), ahead: _second);
        await ctx.time.pass(const Duration(seconds: 4));
      }

      expect((ctx.position - const Duration(minutes: 1, seconds: 3)).inMilliseconds.abs(), lessThan(20));
    });

    check('that are late are caught up with by meeting the group further on', (ctx) async {
      ctx.device.seekTime = const Duration(milliseconds: 800);
      ctx.device.landing = const Duration(milliseconds: -200);
      await ctx.enter();
      await ctx.queue(['a1']);

      await ctx.command('Unpause', position: const Duration(minutes: 1), ahead: const Duration(seconds: -20));
      await ctx.time.pass(const Duration(seconds: 10));

      expect((ctx.position - const Duration(minutes: 1, seconds: 30)).inMilliseconds.abs(), lessThan(20));
    });

    check('that leave no time to get there are caught up with too', (ctx) async {
      ctx.device.seekTime = const Duration(milliseconds: 800);
      await ctx.enter();
      await ctx.queue(['a1']);

      await ctx.command('Unpause', position: const Duration(minutes: 1), ahead: const Duration(milliseconds: 300));
      await ctx.time.pass(const Duration(milliseconds: 10300));

      expect((ctx.position - const Duration(minutes: 1, seconds: 10)).inMilliseconds.abs(), lessThan(20));
    });

    check('that are taken back before they are due do nothing', (ctx) async {
      await ctx.enter();
      await ctx.queue(['a1']);

      await ctx.command('Unpause', ahead: _second);
      await ctx.time.pass(const Duration(milliseconds: 500));
      await ctx.command('Pause');
      await ctx.time.pass(const Duration(seconds: 3));

      expect(ctx.device.current.log, isNot(contains('play')));
    });

    check('to pause bring everyone to the same place', (ctx) async {
      await ctx.watch();
      await ctx.time.pass(const Duration(seconds: 5));

      await ctx.command('Pause', position: const Duration(seconds: 3));

      expect(ctx.isPlaying, isFalse);
      expect(ctx.position, const Duration(seconds: 3));
    });

    check('to seek are answered once, with the place asked for and not where it landed', (ctx) async {
      await ctx.watch();
      ctx.device
        ..seekTime = _second
        ..landing = const Duration(milliseconds: 700);
      final before = ctx.asked.length;

      await ctx.command('Seek', position: const Duration(minutes: 5));
      expect(ctx.asked, hasLength(before));
      await ctx.time.pass(const Duration(seconds: 2));

      expect(ctx.asked.skip(before), ['Ready']);
      expect(ctx.lastTo('Ready')['PositionTicks'], const Duration(minutes: 5).inTicks);
      expect(ctx.isPlaying, isFalse);
    });

    check('to go back start once, and on time, where the picture can only begin later', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 5));
      ctx.device.landing = const Duration(seconds: 4);

      await ctx.command('Seek', position: const Duration(minutes: 1));
      await ctx.time.pass(_second);
      await ctx.command('Unpause', position: const Duration(minutes: 1), ahead: _second);
      final log = ctx.device.current.log..clear();
      await ctx.time.pass(const Duration(seconds: 16));

      expect(log.where((order) => order == 'play'), hasLength(1));
      expect(log.last, 'play');
      expect(ctx.position, const Duration(minutes: 1, seconds: 15));
    });

    check('that come while the video loads are made good once it is there', (ctx) async {
      ctx.device.openTime = const Duration(seconds: 3);
      await ctx.enter();
      await ctx.queue(['a1']);

      await ctx.command('Seek', position: const Duration(minutes: 4));
      await ctx.time.pass(const Duration(seconds: 4));

      expect(ctx.position, const Duration(minutes: 4));
      expect(ctx.lastTo('Ready')['PositionTicks'], const Duration(minutes: 4).inTicks);
    });

    for (final (what, entry, group) in [('entry', 'b1', 'g1'), ('group', 'a1', 'g2')]) {
      check('for another $what are ignored', (ctx) async {
        await ctx.watch();

        await ctx.command('Pause', entry: entry, group: group);

        expect(ctx.isPlaying, isTrue);
      });
    }

    check('to stop close the video, and the next thing opens again', (ctx) async {
      await ctx.watch();

      await ctx.command('Stop', entry: '00000000000000000000000000000000');
      expect(ctx.player.isIdle, isTrue);
      expect(ctx.asked, isNot(contains('SetIgnoreWait')));

      await ctx.queue(['b1']);
      expect(ctx.player.playback.state.value.item!.id, 'b');
    });
  });

  group('the viewer', () {
    check('pauses at once here, and asks the group for the rest', (ctx) async {
      await ctx.watch();

      await ctx.player.togglePause();
      expect(ctx.isPlaying, isFalse);
      expect(ctx.asked.last, 'Pause');

      await ctx.player.togglePause();
      expect(ctx.asked.last, 'Unpause');
      expect(ctx.isPlaying, isFalse);
    });

    check('seeks at once here, and the group hears of quick presses once', (ctx) async {
      await ctx.watch();
      final before = ctx.asked.length;

      for (var i = 0; i < 4; i++) {
        await ctx.player.seekBy(const Duration(seconds: 30));
        await ctx.time.pass(const Duration(milliseconds: 100));
      }
      final target = ctx.position;
      expect(target, greaterThanOrEqualTo(const Duration(minutes: 2)));
      await ctx.time.pass(groupSeekRest);

      expect(ctx.asked.skip(before), ['Seek']);
      expect(ctx.lastTo('Seek')['PositionTicks'], target.inTicks);
    });

    check('goes back to the group when it does not answer', (ctx) async {
      await ctx.watch();

      await ctx.player.pause();
      await ctx.time.pass(groupQueueLimit);
      expect(ctx.asked.last, 'Ready');
      await ctx.command('Unpause', ahead: const Duration(seconds: -4));
      await ctx.time.pass(const Duration(seconds: 2));

      expect(ctx.isPlaying, isTrue);
    });

    check('plays something else, and the group is asked to', (ctx) async {
      await ctx.watch();

      await ctx.player.playAll([BaseItemDto(_film('c')), BaseItemDto(_film('b'))], from: _second);
      expect(ctx.player.playback.state.value.item!.id, 'a');
      expect(ctx.lastTo('SetNewQueue'), {
        'PlayingQueue': ['c', 'b'],
        'PlayingItemPosition': 0,
        'StartPositionTicks': _second.inTicks,
      });

      await ctx.time.pass(groupQueueLimit);
      expect(ctx.notices.last, GroupNoticeKind.refused);
    });

    check('changes the queue through the group', (ctx) async {
      await ctx.watch();
      final film = BaseItemDto(_film('c'));

      ctx.player.queue
        ..addNext([film])
        ..add([film])
        ..move('b1', 0)
        ..remove('b1')
        ..keepCurrent()
        ..setRepeat(RepeatMode.repeatAll)
        ..setOrder(PlaybackOrder.shuffle);
      await ctx.player.next();
      await ctx.time.settle();

      expect(ctx.asked.skip(ctx.asked.indexOf('Queue')), [
        'Queue',
        'Queue',
        'MovePlaylistItem',
        'RemoveFromPlaylist',
        'RemoveFromPlaylist',
        'SetRepeatMode',
        'SetShuffleMode',
        'SetPlaylistItem',
      ]);
      expect(ctx.lastTo('RemoveFromPlaylist'), containsPair('ClearPlaylist', true));
      expect(ctx.lastTo('SetPlaylistItem'), {'PlaylistItemId': 'b1'});
      expect(ctx.lastTo('SetShuffleMode'), {'Mode': 'Shuffle'});
    });

    check('hears that the server is out of reach', (ctx) async {
      await ctx.watch();
      ctx.server.answers['POST /SyncPlay/Unpause'] = const ServerUnreachable('');

      await ctx.player.unpause();

      expect(ctx.notices.last, GroupNoticeKind.failed);
      expect(ctx.sut.group.value, isNotNull);
    });

    check('hears only once that something could not be sent', (ctx) async {
      await ctx.watch();
      ctx.server.answers['POST /SyncPlay/SetNewQueue'] = const ServerUnreachable('');

      await ctx.player.playAll([BaseItemDto(_film('c'))]);
      await ctx.time.pass(groupQueueLimit);

      expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.failed]);
    });

    check('leaves the video but not the group, which goes on without this device', (ctx) async {
      await ctx.watch();

      await ctx.player.stop();
      await ctx.time.settle();
      expect(ctx.sut.isAside.value, isTrue);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});

      await ctx.command('Pause', position: const Duration(minutes: 8));
      await ctx.queue(['b1'], from: const Duration(minutes: 9));
      expect(ctx.player.isIdle, isTrue);

      ctx.sut.comeBack();
      await ctx.time.pass(_second);

      expect(ctx.sut.isAside.value, isFalse);
      expect(ctx.player.playback.state.value.item!.id, 'b');
      expect(ctx.position, const Duration(minutes: 9));
      expect(ctx.asked.sublist(ctx.asked.length - 2), ['SetIgnoreWait', 'Ready']);
    });

    check('is not waited for, also when saying so fails at first', (ctx) async {
      await ctx.watch();
      ctx.server.answers['POST /SyncPlay/SetIgnoreWait'] = const Sequence([ServerUnreachable(''), 204]);

      await ctx.player.stop();
      await ctx.time.pass(reconnectDelays.first);

      expect(ctx.asked.where((request) => request == 'SetIgnoreWait'), hasLength(2));
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
    });

    check('is waited for again when they came back before saying otherwise worked', (ctx) async {
      await ctx.watch();
      ctx.server.answers['POST /SyncPlay/SetIgnoreWait'] = const Sequence([ServerUnreachable(''), 204]);

      await ctx.player.stop();
      await ctx.time.settle();
      ctx.sut.comeBack();
      await ctx.time.pass(reconnectDelays[1]);

      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
    });

    check('hears of a refusal only after the group had time to answer', (ctx) async {
      await ctx.watch();
      await ctx.player.stop();
      await ctx.time.settle();
      final slow = ctx.server.answers['POST /SyncPlay/SetNewQueue'] = Completer<Object?>();

      unawaited(ctx.player.playAll([BaseItemDto(_film('c'))]));
      await ctx.time.pass(groupQueueLimit * 2);
      slow.complete(null);
      await ctx.time.pass(groupQueueLimit ~/ 2);
      await ctx.queue(['c1']);
      await ctx.time.pass(groupQueueLimit);

      expect(ctx.notices, isNot(contains(GroupNoticeKind.refused)));
      expect(ctx.player.playback.state.value.item!.id, 'c');
    });

    check('hears of no refusal when the queue is quicker than the answer', (ctx) async {
      await ctx.watch();
      final slow = ctx.server.answers['POST /SyncPlay/SetNewQueue'] = Completer<Object?>();

      unawaited(ctx.player.playAll([BaseItemDto(_film('c'))]));
      await ctx.time.settle();
      await ctx.queue(['c1']);
      slow.complete(null);
      await ctx.time.pass(groupQueueLimit);

      expect(ctx.notices, isNot(contains(GroupNoticeKind.refused)));
    });

    check('is back once the group takes what was put on from outside', (ctx) async {
      await ctx.watch();
      await ctx.player.stop();
      await ctx.time.settle();

      await ctx.player.playAll([BaseItemDto(_film('c'))]);
      expect(ctx.sut.isAside.value, isTrue);

      await ctx.queue(['c1']);
      await ctx.time.pass(_second);

      expect(ctx.sut.isAside.value, isFalse);
      expect(ctx.player.playback.state.value.item!.id, 'c');
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
    });

    check('is not waited for when the group refuses what was put on from outside', (ctx) async {
      await ctx.watch();
      await ctx.player.stop();
      await ctx.time.settle();

      await ctx.player.playAll([BaseItemDto(_film('c'))]);
      await ctx.time.pass(groupQueueLimit);
      expect(ctx.notices.last, GroupNoticeKind.refused);
      await ctx.queue(['b1']);

      expect(ctx.sut.isAside.value, isTrue);
      expect(ctx.player.isIdle, isTrue);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
    });

    check('comes back to where the group is by now', (ctx) async {
      await ctx.watch();
      await ctx.player.stop();
      await ctx.time.pass(const Duration(minutes: 3));

      ctx.sut.comeBack();
      await ctx.time.settle();

      expect((ctx.position - const Duration(minutes: 3)).abs(), lessThan(const Duration(milliseconds: 600)));
    });

    check('is waited for only once what they came back to is there, also when they pause it before', (ctx) async {
      await ctx.watch();
      await ctx.player.stop();
      await ctx.time.settle();
      ctx.device.openTime = const Duration(seconds: 3);
      final before = ctx.asked.length;

      ctx.sut.comeBack();
      await ctx.time.pass(_second);
      await ctx.player.pause();
      await ctx.time.pass(const Duration(seconds: 4));

      expect(ctx.asked.skip(before), ['Pause', 'SetIgnoreWait', 'Ready']);
    });

    check('leaves the group, and the video goes on alone', (ctx) async {
      await ctx.watch();

      await ctx.sut.leave();
      await ctx.command('Pause');
      await ctx.update('GroupLeft', 'g1');

      expect(ctx.isPlaying, isTrue);
      expect(ctx.player.director, isNull);
      expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.left]);
    });
  });

  group('at the end', () {
    check('everyone asks for the next one', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 19, seconds: 55));

      ctx.device.current.end();
      await ctx.time.settle();

      expect(ctx.lastTo('NextItem'), {'PlaylistItemId': 'a1'});
    });

    check('asks again when the first request is lost', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 19, seconds: 55));
      ctx.server.answers['POST /SyncPlay/NextItem'] = const Sequence([ServerUnreachable(''), 204]);
      Iterable<String> asked() => ctx.asked.where((request) => request == 'NextItem');

      ctx.device.current.end();
      await ctx.time.pass(reconnectDelays.first);
      expect(asked(), hasLength(2));

      await ctx.time.pass(reconnectDelays[1]);
      expect(asked(), hasLength(2));
    });

    check('stops asking once the group is further', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 19, seconds: 55));
      ctx.server.answers['POST /SyncPlay/NextItem'] = const ServerUnreachable('');

      ctx.device.current.end();
      await ctx.time.settle();
      await ctx.queue(['a1', 'b1'], index: 1, reason: 'NextItem');
      await ctx.time.pass(reconnectDelays.last);

      expect(ctx.asked.where((request) => request == 'NextItem'), hasLength(1));
    });

    check('goes on alone when the group is lost before it took anyone along', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 19, seconds: 55));
      ctx.server.answers['POST /SyncPlay/NextItem'] = 403;

      ctx.device.current.end();
      await ctx.time.settle();

      expect(ctx.sut.group.value, isNull);
      expect(ctx.player.playback.state.value.item!.id, 'b');
      expect(ctx.isPlaying, isTrue);
    });

    check('but not for a video the group has left behind', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 19, seconds: 55));
      final session = ctx.device.current;
      ctx.device.openTime = const Duration(seconds: 2);

      await ctx.queue(['a1', 'b1'], index: 1, reason: 'NextItem');
      session.end();
      await ctx.time.pass(const Duration(seconds: 3));

      expect(ctx.asked, isNot(contains('NextItem')));
    });

    check('of the last one the video closes, and the group stays', (ctx) async {
      await ctx.enter();
      await ctx.queue(['a1'], from: const Duration(minutes: 19, seconds: 55));
      await ctx.command('Unpause', position: const Duration(minutes: 19, seconds: 55));
      await ctx.time.pass(const Duration(seconds: 3));

      ctx.device.current.end();
      await ctx.time.settle();

      expect(ctx.player.isIdle, isTrue);
      expect(ctx.sut.isAside.value, isFalse);
      expect(ctx.asked, isNot(contains('NextItem')));
    });

    check('the video of the last one opens again when someone goes back', (ctx) async {
      await ctx.enter();
      await ctx.queue(['a1'], from: const Duration(minutes: 19, seconds: 55));
      await ctx.command('Unpause', position: const Duration(minutes: 19, seconds: 55));
      await ctx.time.pass(const Duration(seconds: 3));
      ctx.device.current.end();
      await ctx.time.settle();

      await ctx.command('Seek', position: const Duration(minutes: 18));
      await ctx.time.pass(_second);

      expect(ctx.player.isIdle, isFalse);
      expect(ctx.position, const Duration(minutes: 18));
      expect(ctx.asked.last, 'Ready');
      expect(ctx.lastTo('Ready')['PositionTicks'], const Duration(minutes: 18).inTicks);
    });

    check('a video that is over opens again when someone goes back before the group moves on', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 19, seconds: 55));
      ctx.server.answers['POST /SyncPlay/NextItem'] = const ServerUnreachable('');
      ctx.device.current.end();
      await ctx.time.settle();

      await ctx.command('Seek', position: const Duration(minutes: 18));
      await ctx.time.pass(reconnectDelays[1]);

      expect(ctx.asked.where((request) => request == 'NextItem'), hasLength(1));
      expect(ctx.position, const Duration(minutes: 18));
      expect(ctx.lastTo('Ready')['PositionTicks'], const Duration(minutes: 18).inTicks);
    });
  });

  group('a device that cannot keep up', () {
    check('asks the others to wait, and then sets the pace', (ctx) async {
      await ctx.watch();
      await ctx.time.pass(const Duration(seconds: 2));

      ctx.device.current.freeze();
      await ctx.time.pass(const Duration(seconds: 2));
      expect(ctx.asked, isNot(contains('Buffering')));
      await ctx.time.pass(const Duration(seconds: 4));
      expect(ctx.asked.last, 'Buffering');

      ctx.device.current.thaw();
      await ctx.time.pass(const Duration(seconds: 1));
      expect(ctx.lastTo('Ready'), containsPair('IsPlaying', true));

      // The others are told to wait for it, so there is nothing to catch up with.
      final log = [...ctx.device.current.log];
      await ctx.time.pass(const Duration(seconds: 20));
      expect(ctx.device.current.log, log);
      expect(ctx.asked.where((request) => request == 'Buffering'), hasLength(1));
    });

    check('does not hold up a group that went on without it', (ctx) async {
      await ctx.watch();
      ctx.device.current.freeze();
      await ctx.time.pass(const Duration(seconds: 6));

      await ctx.command('Unpause', position: const Duration(seconds: 6), ahead: _second);
      ctx.device.current.freeze();
      await ctx.time.pass(const Duration(seconds: 1));
      ctx.device.current.freeze();
      await ctx.time.pass(const Duration(seconds: 10));

      expect(ctx.asked.where((request) => request == 'Buffering'), hasLength(1));
    });

    check('skips after a short stall', (ctx) async {
      await ctx.watch();
      await ctx.time.pass(const Duration(seconds: 2));

      ctx.device.current.freeze();
      await ctx.time.pass(const Duration(seconds: 2));
      ctx.device.current.thaw();
      await ctx.time.pass(const Duration(seconds: 6));

      expect(ctx.asked, isNot(contains('Buffering')));
      expect((ctx.position - const Duration(seconds: 10)).inMilliseconds.abs(), lessThan(20));
    });

    check('stays behind when it was told not to skip', (ctx) async {
      ctx.settings.isCatchingUp.value = false;
      await ctx.watch();
      final log = [...ctx.device.current.log];

      ctx.device.current.freeze();
      await ctx.time.pass(const Duration(seconds: 2));
      ctx.device.current.thaw();
      await ctx.time.pass(const Duration(seconds: 6));

      expect(ctx.device.current.log, log);
    });

    check('stops skipping for a while when that does not help', (ctx) async {
      await ctx.watch();
      final before = ctx.device.current.log.length;

      // Whatever it does, it ends up two seconds behind.
      ctx.device
        ..landing = const Duration(seconds: 2)
        ..startTime = const Duration(seconds: 4);
      ctx.device.current.freeze();
      await ctx.time.pass(const Duration(seconds: 2));
      ctx.device.current.thaw();
      await ctx.time.pass(const Duration(seconds: 50));

      final skips = ctx.device.current.log.skip(before).where((entry) => entry.startsWith('seek'));
      expect(skips, hasLength(catchUpAttempts));
    });

    check('plays ahead for speakers that lag', (ctx) async {
      ctx.settings.lead.value = 250;

      await ctx.watch();
      await ctx.time.pass(_second);

      expect(ctx.position, const Duration(milliseconds: 1250));
    });

    check('is not waited for when it was set that way', (ctx) async {
      ctx.settings.isWaitedFor.value = false;

      await ctx.enter();
      await ctx.time.settle();
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});

      ctx.settings.isWaitedFor.value = true;
      await ctx.time.settle();
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
    });

    check('lets the others go on when it cannot play, and joins in once it can', (ctx) async {
      await ctx.enter();
      ctx.device.isBroken = true;
      await ctx.queue(['a1']);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
      expect(ctx.asked, isNot(contains('Ready')));

      ctx.device.isBroken = false;
      await ctx.player.retry();
      await ctx.time.settle();

      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
      expect(ctx.asked.last, 'Ready');
    });
  });

  group('a device that takes the sound away', () {
    const minute = Duration(minutes: 1);
    const near = Duration(milliseconds: 20);

    /// The group plays from [position] on. Getting there takes a moment.
    Future<void> unpause(_Context ctx, {String entry = 'a1', Duration position = Duration.zero}) async {
      await ctx.command('Unpause', entry: entry, position: position);
      await ctx.time.pass(_second * 2);
    }

    /// The group plays, and has done so for a minute since the sound was gone here.
    Future<List<String>> lose(_Context ctx) async {
      await ctx.watch();
      ctx.device.current.interrupt();
      ctx.device.current.log.clear();
      await ctx.time.pass(minute);
      return ctx.device.current.log;
    }

    check('leaves the others alone, and nobody waits for it', (ctx) async {
      await lose(ctx);

      expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
      expect(ctx.asked, isNot(contains('Pause')));
      expect(ctx.asked, isNot(contains('Buffering')));
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
    });

    check('does nothing the group says, because that would take the sound from whoever has it', (ctx) async {
      final log = await lose(ctx);

      for (final order in ['Pause', 'Seek', 'Unpause']) {
        await ctx.command(order, position: minute * 5);
        await ctx.time.pass(_second);
      }

      expect(log, isEmpty);
      expect(ctx.isPlaying, isFalse);
    });

    check('joins in where the group is once it gives the sound back', (ctx) async {
      await lose(ctx);
      await ctx.command('Unpause', position: minute * 5);
      await ctx.time.pass(minute);

      ctx.device.current.release();
      await ctx.time.settle();
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
      expect(ctx.asked.last, 'Ready');
      expect(ctx.lastTo('Ready'), containsPair('PositionTicks', (minute * 6).inTicks));
      expect(ctx.isPlaying, isFalse, reason: 'only the group knows whether it plays');
      await unpause(ctx, position: minute * 6);

      expect(ctx.isPlaying, isTrue);
      expect((ctx.position - minute * 6 - _second * 2).abs(), lessThan(near));
    });

    check('leaves a group paused that was paused meanwhile', (ctx) async {
      await lose(ctx);
      await ctx.command('Pause', position: minute * 2);

      ctx.device.current.release();
      await ctx.time.pass(_second);

      expect(ctx.lastTo('Ready'), containsPair('PositionTicks', (minute * 2).inTicks));
      expect(ctx.asked, isNot(contains('Unpause')));
      expect((ctx.isPlaying, ctx.position), (false, minute * 2));
    });

    check('has a viewer who presses play back in the group', (ctx) async {
      await lose(ctx);

      await ctx.player.togglePause();
      await ctx.time.settle();
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
      expect(ctx.asked, containsAll(['Ready', 'Unpause']));
      await unpause(ctx, position: minute);

      expect(ctx.isPlaying, isTrue);
    });

    check('does not overrule a viewer who presses pause, for the whole group', (ctx) async {
      await lose(ctx);

      await ctx.player.pause();
      await ctx.time.settle();
      ctx.device.current.release();
      await ctx.time.settle();
      expect(ctx.asked.last, 'Pause');
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
      expect(ctx.isPlaying, isFalse);
      await unpause(ctx, position: minute);

      expect(ctx.isPlaying, isTrue, reason: 'someone in the group wants to go on');
    });

    check('still goes on by itself after a viewer moved around meanwhile', (ctx) async {
      final log = await lose(ctx);

      await ctx.player.seekTo(minute * 3);
      await ctx.time.pass(groupSeekRest);
      expect(log, ['seek 180000']);
      expect(ctx.lastTo('Seek'), containsPair('PositionTicks', (minute * 3).inTicks));
      ctx.device.current.release();
      await ctx.time.settle();

      expect(ctx.asked.last, 'Ready');
    });

    check('keeps quiet in what the group plays next, until a viewer wants it', (ctx) async {
      await lose(ctx);

      await ctx.queue(['a1', 'b1'], index: 1, reason: 'NextItem');
      await ctx.time.pass(_second);
      await unpause(ctx, entry: 'b1');
      expect(ctx.player.playback.state.value.item!.id, 'b');
      expect(ctx.device.current.log, isNot(contains('play')));
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
      await ctx.player.unpause();
      await ctx.time.settle();
      await unpause(ctx, entry: 'b1');

      expect(ctx.isPlaying, isTrue);
    });

    check('joins in with what the group plays by then once it gives the sound back', (ctx) async {
      await lose(ctx);
      await ctx.queue(['a1', 'b1'], index: 1, reason: 'NextItem');
      await ctx.time.pass(_second);
      await unpause(ctx, entry: 'b1');
      expect(ctx.isPlaying, isFalse);

      ctx.device.current.release();
      await ctx.time.settle();
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
      expect(ctx.asked.last, 'Ready');
      expect(ctx.lastTo('Ready'), containsPair('PositionTicks', (_second * 2).inTicks));
      await unpause(ctx, entry: 'b1', position: _second * 2);

      expect(ctx.isPlaying, isTrue);
    });

    check('has a viewer hear what the group plays next when they press play while that loads', (ctx) async {
      await lose(ctx);
      ctx.device.openTime = const Duration(seconds: 3);
      await ctx.queue(['a1', 'b1'], index: 1, reason: 'NextItem');

      await ctx.player.unpause();
      await ctx.time.pass(const Duration(seconds: 4));
      await unpause(ctx, entry: 'b1');

      expect(ctx.isPlaying, isTrue);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
    });

    check('while it is stuck does not have the others wait', (ctx) async {
      await ctx.watch();
      await ctx.time.pass(_second);
      ctx.device.current.freeze();
      await ctx.time.pass(_second * 2);

      ctx.device.current.interrupt();
      await ctx.time.pass(groupPatience * 2);

      expect(ctx.asked, isNot(contains('Buffering')));
    });

    check('while the others wait for it is ready once', (ctx) async {
      await ctx.watch();
      await ctx.time.pass(_second);
      ctx.device.current.freeze();
      await ctx.time.pass(groupPatience * 2);
      expect(ctx.asked.last, 'Buffering');
      final before = ctx.asked.length;

      ctx.device.current.interrupt();
      await ctx.time.settle();
      ctx.device.current.release();
      await ctx.time.pass(_second);

      expect(ctx.asked.skip(before), ['SetIgnoreWait', 'SetIgnoreWait', 'Ready']);
    });

    check('and hides the app has music back in the group when someone returns to it', (ctx) async {
      ctx.server.answers['GET /Items/a'] = {..._film('a'), 'Type': 'Audio', 'MediaType': 'Audio'};
      await ctx.watch();
      ctx.device.current.interrupt(isBrief: true);
      await ctx.time.settle();
      await ctx.player.suspend();
      await ctx.time.pass(_second * 10);

      ctx.player.resume();
      await ctx.time.pass(_second);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
      expect(ctx.asked.last, 'Ready');
      await unpause(ctx, position: _second * 12);

      expect(ctx.isPlaying, isTrue);
      expect(ctx.device.sessions, hasLength(2));
    });

    check('has a viewer hear what they choose next', (ctx) async {
      await lose(ctx);

      await ctx.player.next();
      await ctx.queue(['a1', 'b1'], index: 1, reason: 'SetCurrentItem');
      await ctx.time.pass(_second);
      await unpause(ctx, entry: 'b1');

      expect(ctx.isPlaying, isTrue);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
    });

    check('has a viewer hear what they put on for the group', (ctx) async {
      await lose(ctx);

      await ctx.player.playAll([BaseItemDto(_film('c'))]);
      await ctx.queue(['c1']);
      await ctx.time.pass(_second);
      await unpause(ctx, entry: 'c1');

      expect(ctx.isPlaying, isTrue);
    });

    check('has a viewer hear what they come back to', (ctx) async {
      await lose(ctx);

      await ctx.player.stop();
      await ctx.time.settle();
      ctx.sut.comeBack();
      await ctx.time.pass(_second);
      await unpause(ctx, position: minute);

      expect(ctx.isPlaying, isTrue);
    });

    check('that the group stopped meanwhile lets it hear what comes after', (ctx) async {
      await lose(ctx);

      await ctx.command('Stop');
      await ctx.time.pass(minute);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
      await ctx.queue(['b1']);
      await ctx.time.pass(_second);
      await unpause(ctx, entry: 'b1');

      expect(ctx.player.playback.state.value.item!.id, 'b');
      expect(ctx.isPlaying, isTrue);
    });

    for (final (what, isAsked) in [('by itself is not heard', false), ('for a viewer who tried again is', true)]) {
      check('and what plays after it failed $what', (ctx) async {
        await lose(ctx);
        ctx.device.isBroken = true;
        await ctx.queue(['b1'], reason: 'NextItem');
        await ctx.time.pass(_second);

        ctx.device.isBroken = false;
        await (isAsked ? ctx.player.unpause() : ctx.player.retry());
        await ctx.time.pass(_second);
        await unpause(ctx, entry: 'b1');

        expect(ctx.isPlaying, isAsked);
        expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': !isAsked});
      });
    }

    group('while the line drops', () {
      Future<void> comeBack(_Context ctx) async {
        await ctx.watch();
        ctx.device.current.interrupt();
        await ctx.time.settle();
        ctx.line.drop();
        await ctx.time.settle();
        ctx.line.open();
        await ctx.time.settle();
        await ctx.welcome();
        await ctx.queue(['a1', 'b1'], from: minute, stamp: 1);
        await unpause(ctx, position: minute);
      }

      check('is as quiet back in the group', (ctx) async {
        await comeBack(ctx);

        expect(ctx.isPlaying, isFalse);
        expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
      });

      check('joins in once it gives the sound back', (ctx) async {
        await comeBack(ctx);

        ctx.device.current.release();
        await ctx.time.settle();
        await unpause(ctx, position: minute);

        expect(ctx.isPlaying, isTrue);
      });
    });

    check('before someone joins a group does not count there', (ctx) async {
      await ctx.player.playAll([BaseItemDto(_film('a'))]);
      ctx.device.current.interrupt();

      await ctx.watch();

      expect(ctx.isPlaying, isTrue);
      expect(ctx.asked, isNot(contains('SetIgnoreWait')));
    });
  });

  group('a channel', () {
    Iterable<String> moves(_Context ctx) => ctx.device.current.log.where((entry) => entry.startsWith('seek'));

    /// The group has had it on for five minutes. The server takes nobody for being further on than its beginning.
    Future<void> joinLate(_Context ctx) async {
      await ctx.enter();
      await ctx.queue(['t1'], from: const Duration(minutes: 5));
      await ctx.time.pass(_second);
    }

    check('stops and goes on where it is', (ctx) async {
      await joinLate(ctx);
      await ctx.command('Unpause', position: const Duration(minutes: 5), entry: 't1', ahead: _second);
      expect(ctx.isPlaying, isFalse);
      await ctx.time.pass(_second * 11);
      expect(ctx.position, _second * 10);

      await ctx.command('Pause', position: const Duration(minutes: 5, seconds: 10), entry: 't1');
      await ctx.time.pass(const Duration(minutes: 1));
      expect((ctx.isPlaying, ctx.position), (false, _second * 10));
      await ctx.command('Unpause', position: const Duration(minutes: 5, seconds: 10), entry: 't1');
      await ctx.time.pass(_second * 5);

      expect((ctx.device.sessions.length, ctx.position), (1, _second * 15));
      expect(moves(ctx), isEmpty);
    });

    check('that was on already is joined without holding anyone up', (ctx) async {
      await joinLate(ctx);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
      final answers = ctx.asked.length;

      // The server asks for what nobody can do, and would ask again after every answer.
      await ctx.command('Seek', position: const Duration(minutes: 5), entry: 't1');
      await ctx.time.pass(_second);

      expect(ctx.asked, hasLength(answers));
      expect(ctx.device.sessions, hasLength(1));
      await ctx.queue(['t1'], reason: 'SetCurrentItem');
      await ctx.time.pass(_second);
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': false});
    });

    check('that gets stuck holds nobody up', (ctx) async {
      await joinLate(ctx);
      await ctx.command('Unpause', position: const Duration(minutes: 5), entry: 't1');
      await ctx.time.pass(_second);

      ctx.device.current.freeze();
      await ctx.time.pass(groupPatience * 2);

      expect(ctx.asked, isNot(contains('Buffering')));
    });

    check('that goes on after the device took the sound away holds nobody up', (ctx) async {
      await ctx.enter();
      await ctx.queue(['t1']);
      await ctx.command('Unpause', entry: 't1');
      await ctx.time.pass(_second * 10);

      ctx.device.current.interrupt();
      await ctx.time.settle();
      ctx.device.current.release();
      await ctx.time.settle();
      await ctx.command('Unpause', position: _second * 10, entry: 't1');

      expect(ctx.isPlaying, isTrue);
      expect(ctx.device.sessions, hasLength(1));
      expect(ctx.lastTo('SetIgnoreWait'), {'IgnoreWait': true});
    });

    check('goes to live by tuning in again, together', (ctx) async {
      await ctx.enter();
      await ctx.queue(['t1']);
      await ctx.command('Unpause', entry: 't1');
      await ctx.time.pass(_second * 10);
      await ctx.command('Pause', position: _second * 10, entry: 't1');
      ctx.relay.seconds = List.filled(80, 3);
      await ctx.time.pass(const Duration(minutes: 2));
      expect(ctx.player.playback.isBehind, isTrue);

      await ctx.player.catchUp();
      await ctx.time.settle();
      expect(ctx.asked.last, 'SetPlaylistItem');
      expect(ctx.lastTo('SetPlaylistItem'), {'PlaylistItemId': 't1'});
      expect(ctx.device.sessions, hasLength(1));
      await ctx.queue(['t1'], reason: 'SetCurrentItem');
      await ctx.time.pass(_second);

      expect(ctx.device.sessions, hasLength(2));
      expect(ctx.lastTo('Ready'), allOf(containsPair('PositionTicks', 0), containsPair('PlaylistItemId', 't1')));
      expect(ctx.asked, isNot(contains('SetIgnoreWait')));
    });

    check('cannot be moved in, unlike a film', (ctx) async {
      await ctx.watch();
      expect(ctx.player.canSeek, isTrue);

      await ctx.queue(['t1']);
      await ctx.time.pass(_second);
      expect(ctx.player.canSeek, isFalse);
      final leaving = ctx.sut.leave();
      await ctx.time.settle();
      await leaving;

      expect(ctx.player.canSeek, isTrue);
    });
  });

  group('a line that drops', () {
    check('leaves the video going, and takes up the group again', (ctx) async {
      await ctx.watch();

      ctx.line.drop();
      await ctx.time.pass(const Duration(seconds: 3));
      expect(ctx.sut.group.value!.isLost, isTrue);
      expect(ctx.player.director, isNull);
      expect(ctx.isPlaying, isTrue);

      ctx.line.open();
      await ctx.time.settle();
      await ctx.welcome();
      // The same queue as before, with the same time.
      await ctx.queue(['a1', 'b1'], from: const Duration(seconds: 9), stamp: 1);
      await ctx.time.pass(_second);

      expect(ctx.sut.group.value!.isLost, isFalse);
      expect(ctx.device.sessions, hasLength(1));
      expect(ctx.position, const Duration(seconds: 9));
      expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.lost, GroupNoticeKind.returned]);
    });

    check('is not the end when the server refuses something from before', (ctx) async {
      await ctx.watch();
      final answer = Completer<Object?>();
      ctx.server.answers['POST /SyncPlay/Pause'] = answer;

      unawaited(ctx.player.pause());
      await ctx.time.settle();
      ctx.line.drop();
      answer.completeError(const RequestRejected(403, ''));
      await ctx.time.settle();

      expect(ctx.sut.group.value?.isLost, isTrue);
    });

    for (final (what, answer) in [('is lost', const ServerUnreachable('')), ('comes too early for the server', 503)]) {
      check('and a first request that $what do not cost the group', (ctx) async {
        await ctx.watch();
        // The first one was for entering.
        ctx.server.answers['POST /SyncPlay/Join'] = Sequence([204, answer, 204]);
        ctx.line
          ..drop()
          ..open();
        await ctx.time.settle();
        expect(ctx.sut.group.value!.isLost, isTrue);

        await ctx.time.pass(reconnectDelays.first);
        await ctx.welcome();

        expect(ctx.sut.group.value!.isLost, isFalse);
        expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.lost, GroupNoticeKind.returned]);
      });
    }

    check('twice in a row is still no reason to give up', (ctx) async {
      await ctx.watch();
      ctx.line
        ..drop()
        ..open();
      await ctx.time.settle();

      ctx.line.drop();
      await ctx.time.pass(const Duration(seconds: 4));
      expect(ctx.asked.where((request) => request == 'Join'), hasLength(2));
      ctx.line.open();
      await ctx.time.settle();
      await ctx.welcome();

      expect(ctx.asked.where((request) => request == 'Join'), hasLength(3));
      expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.lost, GroupNoticeKind.returned]);
    });

    check('while entering ends that at once', (ctx) async {
      final entering = ctx.sut.join('g1');
      await ctx.time.settle();

      ctx.line.drop();
      await entering;

      expect(ctx.notices, [GroupNoticeKind.failed]);
      expect(ctx.sut.isEntering.value, isFalse);
    });

    check('to a server that never lets anyone back in is given up in the end', (ctx) async {
      await ctx.watch();
      ctx.server.answers['POST /SyncPlay/Join'] = 503;

      ctx.line
        ..drop()
        ..open();
      await ctx.time.pass(groupReturnLimit + reconnectDelays.last);
      final asked = ctx.asked.length;
      await ctx.time.pass(const Duration(minutes: 5));

      expect(ctx.sut.group.value, isNull);
      expect(ctx.notices.last, GroupNoticeKind.over);
      expect(ctx.asked, hasLength(asked));
    });

    check('for the hours the device slept is the end of it too, although its own clock stood still', (ctx) async {
      await ctx.watch();
      ctx.line.drop();

      await ctx.time.pass(const Duration(hours: 2));
      ctx.slept = const Duration(hours: 2);
      ctx.line.open();
      await ctx.time.settle();

      expect(ctx.asked.where((request) => request == 'Join'), hasLength(1));
      expect(ctx.sut.group.value, isNull);
      expect(ctx.notices.last, GroupNoticeKind.over);
    });

    check('and a viewer who leaves stay out, even when the server lets them in before it answers', (ctx) async {
      await ctx.watch();
      final slow = ctx.server.answers['POST /SyncPlay/Join'] = Completer<Object?>();
      ctx.line
        ..drop()
        ..open();
      await ctx.time.settle();

      await ctx.sut.leave();
      await ctx.welcome();
      slow.complete(null);
      await ctx.time.settle();

      expect(ctx.sut.group.value, isNull);
      expect(ctx.player.director, isNull);
    });

    check('at the end of a video does not cost the group, although the next one starts alone', (ctx) async {
      await ctx.watch(from: const Duration(minutes: 19, seconds: 55));
      ctx.server.answers['POST /SyncPlay/NextItem'] = const ServerUnreachable('');
      ctx.device.current.end();
      await ctx.time.settle();

      ctx.line.drop();
      await ctx.time.settle();
      expect(ctx.player.playback.state.value.item!.id, 'b');
      ctx.line.open();
      await ctx.time.settle();
      await ctx.welcome();

      expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.lost, GroupNoticeKind.returned]);
    });

    check('and a viewer who leaves on the way back stay out', (ctx) async {
      await ctx.watch();
      ctx.line
        ..drop()
        ..open();
      await ctx.time.settle();

      await ctx.sut.leave();
      await ctx.welcome();

      expect(ctx.sut.group.value, isNull);
      expect(ctx.asked.last, 'Leave');
      expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.lost, GroupNoticeKind.left]);
    });

    check('for too long is the end of it', (ctx) async {
      await ctx.watch();

      ctx.line.drop();
      await ctx.time.pass(groupReturnLimit + _second);
      ctx.line.open();
      await ctx.time.settle();

      expect(ctx.sut.group.value, isNull);
      expect(ctx.notices.last, GroupNoticeKind.over);
      expect(ctx.asked.where((request) => request == 'Join'), hasLength(1));
    });

    check('again and again is the end of it too', (ctx) async {
      await ctx.watch();

      for (var i = 0; i <= groupReturns; i++) {
        ctx.line.drop();
        await ctx.time.pass(_second);
        ctx.line.open();
        await ctx.time.settle();
        await ctx.welcome();
      }

      expect(ctx.asked.where((request) => request == 'Join'), hasLength(1 + groupReturns));
      expect(ctx.sut.group.value, isNull);
    });

    check('does not take anyone away from what they put on meanwhile', (ctx) async {
      await ctx.watch();
      ctx.line.drop();
      await ctx.time.settle();

      await ctx.player.playAll([BaseItemDto(_film('c'))]);
      ctx.line.open();
      await ctx.time.settle();

      expect(ctx.asked.where((request) => request == 'Join'), hasLength(1));
      expect(ctx.sut.group.value, isNull);
    });

    check('to a group that ended meanwhile says so once', (ctx) async {
      await ctx.watch();

      ctx.line
        ..drop()
        ..open();
      await ctx.time.settle();
      await ctx.update('GroupDoesNotExist', '');

      expect(ctx.notices, [GroupNoticeKind.joined, GroupNoticeKind.lost, GroupNoticeKind.over]);
      expect(ctx.isPlaying, isTrue);
    });
  });

  group('the others', () {
    check('are counted by asking, because one person can be here twice', (ctx) async {
      await ctx.watch();
      ctx.server.answers['GET /SyncPlay/g1'] = {
        'GroupId': 'g1',
        'Participants': ['Ada', 'Bob', 'Zed'],
      };

      await ctx.update('UserJoined', 'Bob');

      expect(ctx.notices.last, GroupNoticeKind.memberJoined);
      expect(ctx.sut.group.value!.members, ['Ada', 'Bob', 'Zed']);
      expect(ctx.sut.group.value!.activity, GroupStateType.waiting);
    });

    check('or the server can end it, with an ID that has dashes', (ctx) async {
      await ctx.watch();

      await ctx.update('GroupLeft', 'g1', group: 'g-1');

      expect(ctx.sut.group.value, isNull);
      expect(ctx.notices.last, GroupNoticeKind.over);
      expect(ctx.isPlaying, isTrue);
    });

    for (final type in ['NotInGroup', 'GroupDoesNotExist']) {
      check('are gone when the server says $type, which it does without naming a group', (ctx) async {
        await ctx.watch();

        await ctx.update(type, '', group: '00000000000000000000000000000000');

        expect(ctx.sut.group.value, isNull);
        expect(ctx.notices.last, GroupNoticeKind.over);
        expect(ctx.isPlaying, isTrue);
      });
    }

    check('are gone when the server refuses a request', (ctx) async {
      await ctx.watch();
      ctx.server.answers['POST /SyncPlay/Unpause'] = 403;

      await ctx.player.unpause();

      expect(ctx.sut.group.value, isNull);
      expect(ctx.notices.last, GroupNoticeKind.over);
    });
  });
}

/// Knows the time an hour ahead, and takes as long as told for each answer.
class _SlowServer implements ApiTransport {
  _SlowServer(this._time, this._delays);

  final FakeTime _time;
  final List<Duration> _delays;
  int _asked = 0;

  JellyfinClient get client => JellyfinClient(
    route: OneAddress(Uri.parse('http://server')),
    identity: const ClientIdentity(client: 'test', version: '1', device: 'test', deviceId: 'test'),
    transport: this,
  );

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final delay = _delays[_asked++ % _delays.length];
    // All of it on the way there, which is as wrong as a measurement gets.
    await Future<void>.delayed(delay);
    final now = _time.now().add(const Duration(hours: 1)).toIso8601String();
    return ApiResponse(200, {'RequestReceptionTime': now, 'ResponseTransmissionTime': now});
  }
}
