import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';

import 'fake_line.dart';
import 'fake_time.dart';
import 'fakes.dart';
import 'queue_player_test.dart' as queue;

const _second = Duration(seconds: 1);

Map<String, Object?> _item(String id, {int minutes = 40}) => {
  'Id': id,
  'Name': 'Film $id',
  'Type': 'Movie',
  'RunTimeTicks': Duration(minutes: minutes).inTicks,
  'MediaStreams': [
    {'Type': 'Audio', 'Index': 1},
    {'Type': 'Audio', 'Index': 2},
    {'Type': 'Subtitle', 'Index': 3},
  ],
};

Map<String, Object?> _device({
  String id = 's1',
  String deviceId = 'bedroom',
  String name = 'Bedroom',
  String userId = 'u1',
  bool isReachable = true,
  Map<String, Object?>? item,
  Map<String, Object?> play = const {},
  List<Object> queue = const [],
  String? entryId,
}) => {
  'Id': id,
  'DeviceId': deviceId,
  'DeviceName': name,
  'Client': 'Jellyfin Web',
  'UserId': userId,
  'SupportsRemoteControl': isReachable,
  'SupportedCommands': ['SetVolume', 'DisplayMessage'],
  'NowPlayingItem': ?item,
  'NowPlayingQueue': queue,
  'PlaylistItemId': ?entryId,
  'PlayState': {'PositionTicks': 0, 'IsPaused': false, 'VolumeLevel': 50, 'IsMuted': false, ...play},
};

/// People who watch together, and decide together what plays.
class _Group extends Fake implements PlaybackDirector {
  final played = <String?>[];

  @override
  Future<void> play(
    List<BaseItemDto> items, {
    required int start,
    Duration from = Duration.zero,
    TrackChoice tracks = const TrackChoice(),
    bool isShuffled = false,
  }) async => played.addAll([for (final item in items) item.id]);
}

/// Two devices: this one, whose player pretends, and another that is only what the server says of it.
class _Context {
  _Context(this.time) : playing = queue.TestContext(type: 'Movie') {
    server.answers.addAll({
      'GET /Users/Me': {
        'Id': 'u1',
        'Policy': {'SyncPlayAccess': 'CreateAndJoinGroups'},
      },
      'GET /Items': {
        'Items': [_item('a'), _item('b')],
      },
      for (final command in ['Pause', 'Unpause', 'Stop', 'Seek', 'NextTrack', 'PreviousTrack'])
        'POST /Sessions/s1/Playing/$command': 204,
      'POST /Sessions/s1/Playing': 204,
      'POST /Sessions/s1/Command': 204,
    });
    know([_device()]);
    final client = server.client();
    final events = line.events(client);
    final library = Library(client: client, logger: playing.logger);
    Duration steady() => time.now().difference(DateTime.utc(2026));
    sut = RemoteDevices(
      client: client,
      events: events,
      player: player,
      library: library,
      music: Music(client: client, library: library, logger: playing.logger, store: MemoryStore(), accountId: 'u1'),
      syncPlay: syncPlay = SyncPlay(
        client: client,
        events: events,
        player: player,
        library: library,
        profile: Profile(client: client, logger: playing.logger),
        settings: GroupSettings(MemoryStore()),
        steady: steady,
        logger: playing.logger,
      ),
      userId: 'u1',
      steady: steady,
      logger: playing.logger,
    );
    sut.notices.listen((notice) => notices.add(notice.problem));
    sut.started.listen((_) => starts++);
  }

  final FakeTime time;
  final queue.TestContext playing;
  final line = FakeLine();
  final notices = <RemotePlayerProblem>[];
  int starts = 0;
  late final RemoteDevices sut;
  late final SyncPlay syncPlay;

  FakeServer get server => playing.server;

  QueuePlayer get player => playing.sut;

  RemotePlayer get remote => sut.current.value!;

  /// What the server answers when asked who is there.
  void know(List<Object> devices) => server.answers['GET /Sessions'] = devices;

  Future<void> say(List<Object> devices) async {
    line.emit(SessionMessageType.sessions, devices);
    await time.settle();
  }

  Future<void> choose([Map<String, Object?>? device]) async {
    await sut.choose(SessionInfoDto(device ?? _device()));
    await time.settle();
  }

  Map<String, List<String>>? get sentItems => server.to('/Sessions/s1/Playing').lastOrNull?.uri.queryParametersAll;

  List<Object?> get commands => [for (final request in server.to('/Sessions/s1/Command')) request.body];

  RemotePlayer? get elsewhere => sut.elsewhere.remote.value;

  Iterable<Object?> get subscriptions => line.sent
      .cast<Map<String, Object?>>()
      .map((message) => message['MessageType'])
      .where((type) => type != 'KeepAlive');
}

void _check(String description, Future<void> Function(_Context ctx) body) => test(description, () async {
  final time = FakeTime();
  await time.run(() async {
    final ctx = _Context(time);
    ctx.sut.start();
    ctx.line.open();
    await time.settle();
    await body(ctx);
    ctx.sut.stop();
    ctx.line.drop();
  });
});

void main() {
  group('the list of devices', () {
    _check('has those that can be reached now, without this one, and one\'s own first', (ctx) async {
      ctx.know([
        _device(deviceId: 'test', name: 'This one'),
        _device(id: 's2', deviceId: 'attic', name: 'Attic', userId: 'u2'),
        _device(id: 's3', deviceId: 'kitchen', name: 'Kitchen'),
        _device(id: 's4', deviceId: 'old', name: 'Old', isReachable: false),
        _device(),
      ]);

      final devices = await ctx.sut.getDevices();

      expect([for (final device in devices) device.deviceName], ['Bedroom', 'Kitchen', 'Attic']);
      expect(ctx.server.to('/Sessions').single.uri.query, 'controllableByUserId=u1');
    });
  });

  group('choosing a device', () {
    _check('sends what is played from then on there', (ctx) async {
      await ctx.choose();

      await ctx.player.playAll(
        [BaseItemDto(_item('a')), BaseItemDto(_item('b'))],
        start: 1,
        from: const Duration(minutes: 5),
        tracks: const TrackChoice(sourceId: 'v2', audioIndex: 2, subtitleIndex: -1),
      );

      expect(ctx.sentItems, {
        'playCommand': ['PlayNow'],
        'itemIds': ['a', 'b'],
        'startIndex': ['1'],
        'startPositionTicks': ['${const Duration(minutes: 5).inTicks}'],
        'mediaSourceId': ['v2'],
        'audioStreamIndex': ['2'],
        'subtitleStreamIndex': ['-1'],
      });
      expect(ctx.player.isIdle, isTrue);
      expect(ctx.starts, 1);
    });

    _check('takes along what plays here', (ctx) async {
      await ctx.player.play(BaseItemDto(ctx.server.answers['GET /Items/e1']! as Map<String, Object?>));
      await ctx.time.settle();
      expect(ctx.player.isIdle, isFalse);

      await ctx.choose();

      expect(ctx.sentItems!['itemIds']!.first, 'e1');
      expect(ctx.player.isIdle, isTrue);
      expect(ctx.remote.item!.id, 'e1');
      expect(ctx.starts, 1);
    });

    _check('leaves everything here when the server says no', (ctx) async {
      ctx.server.answers['POST /Sessions/s1/Playing'] = 403;
      await ctx.player.play(BaseItemDto(ctx.server.answers['GET /Items/e1']! as Map<String, Object?>));
      await ctx.time.settle();

      await ctx.choose();

      expect(ctx.notices, [RemotePlayerProblem.notAllowed]);
      expect(ctx.sut.current.value, isNull);
      expect(ctx.player.director, isNull);
      expect(ctx.player.isIdle, isFalse);
    });

    _check('says nothing to the server about one that nobody followed', (ctx) async {
      ctx.server.answers['POST /Sessions/s1/Playing'] = 403;
      await ctx.player.play(BaseItemDto(ctx.server.answers['GET /Items/e1']! as Map<String, Object?>));
      await ctx.time.settle();

      await ctx.choose();

      expect(ctx.subscriptions, isEmpty);
    });

    _check('starts a channel there where it is now, however long it was on here', (ctx) async {
      const sources = [
        {'Id': 'e1', 'Container': 'mkv', 'IsInfiniteStream': true, 'SupportsDirectPlay': true},
      ];
      const channel = {'Id': 'e1', 'Type': 'TvChannel', 'MediaSources': sources};
      ctx.server.answers.addAll({
        'GET /Items/e1': channel,
        'POST /Items/e1/PlaybackInfo': {'PlaySessionId': 'e1', 'MediaSources': sources},
      });
      await ctx.player.play(const BaseItemDto(channel));
      await ctx.time.settle();
      expect(ctx.player.playback.state.value.isLive, isTrue);
      ctx.player.playback.position.value = const Duration(minutes: 30);

      await ctx.choose();

      expect(ctx.sentItems!['startPositionTicks'], ['0']);
    });

    for (final (what, act) in <(String, void Function(_Context ctx))>[
      ('something is sent here', (ctx) => ctx.sut.release()),
      ('another person takes over', (ctx) => ctx.sut.stop()),
    ]) {
      _check('is over when $what while playing here still ends', (ctx) async {
        await ctx.player.play(BaseItemDto(ctx.server.answers['GET /Items/e1']! as Map<String, Object?>));
        await ctx.time.settle();
        final close = ctx.playing.player.current.holdClose = Completer();

        final choosing = ctx.sut.choose(SessionInfoDto(_device()));
        await ctx.time.settle();
        act(ctx);
        close.complete();

        expect((await choosing).isMade, isFalse);
        expect(ctx.sut.current.value, isNull);
        expect(ctx.player.director, isNull);
      });
    }

    _check('sends no more than fits in one request', (ctx) async {
      await ctx.choose();

      await ctx.player.playAll([for (var i = 0; i < 400; i++) BaseItemDto(_item('$i'))], start: 200);

      expect(ctx.sentItems!['itemIds'], hasLength(remoteQueueLimit));
      expect(ctx.sentItems!['itemIds']![int.parse(ctx.sentItems!['startIndex']!.single)], '200');
    });

    for (final (what, type, data) in <(String, SessionMessageType, Map<String, Object?>)>[
      (
        'something',
        SessionMessageType.play,
        {
          'ItemIds': ['a'],
        },
      ),
      (
        'a trailer',
        SessionMessageType.generalCommand,
        {
          'Name': 'PlayTrailers',
          'Arguments': {'ItemId': 'a'},
        },
      ),
    ]) {
      _check('ends when $what is sent here, or never two devices would agree', (ctx) async {
        await ctx.choose();

        ctx.line.emit(type, data);
        await ctx.time.settle();

        expect(ctx.sut.current.value, isNull);
        expect(ctx.player.director, isNull);
      });
    }

    _check('holds when someone presses other buttons on a phone', (ctx) async {
      await ctx.choose();

      ctx.line.emit(SessionMessageType.generalCommand, {'Name': 'MoveUp', 'Arguments': const <String, Object?>{}});
      await ctx.time.settle();

      expect(ctx.sut.current.value, isNotNull);
    });
  });

  group('following the device', () {
    _check('subscribes again on every new line, and stops at the end', (ctx) async {
      await ctx.choose();
      ctx.line
        ..drop()
        ..open();
      await ctx.time.settle();
      ctx.sut.release();

      expect(ctx.subscriptions, ['SessionsStart', 'SessionsStart', 'SessionsStop']);
    });

    _check('moves the time on by itself between messages', (ctx) async {
      await ctx.choose();
      await ctx.say([
        _device(item: _item('a'), play: {'PositionTicks': (_second * 60).inTicks}),
      ]);

      await ctx.time.pass(_second * 5);

      expect(ctx.remote.position, _second * 65);
      expect(ctx.server.to('/Sessions'), isEmpty);
    });

    _check('takes a moment without anything for the gap between two episodes', (ctx) async {
      await ctx.choose();
      await ctx.say([_device(item: _item('a'))]);

      await ctx.say([_device()]);
      await ctx.time.pass(remoteGapLimit - _second);
      expect(ctx.remote.item!.id, 'a');
      await ctx.say([_device(item: _item('b'))]);
      await ctx.time.pass(remoteGapLimit);
      expect(ctx.remote.item!.id, 'b');

      await ctx.say([_device()]);
      await ctx.time.pass(remoteGapLimit);
      expect(ctx.remote.item, isNull);
    });

    _check('asks after a device that the server does not talk about', (ctx) async {
      await ctx.choose();
      await ctx.say([_device(id: 's9', deviceId: 'other')]);
      ctx.know([_device(item: _item('a'))]);

      await ctx.time.pass(remoteLookInterval);

      expect(ctx.remote.item!.id, 'a');
    });

    _check('knows it again after its app started anew', (ctx) async {
      await ctx.choose();

      await ctx.say([_device(id: 's5', item: _item('b'))]);
      await ctx.remote.pause();

      expect(ctx.server.requests.last.uri.path, '/Sessions/s5/Playing/Pause');
    });

    _check('knows it again when its app started anew before it played what was sent', (ctx) async {
      ctx.server.answers['POST /Sessions/s5/Playing/Pause'] = 204;
      await ctx.choose();
      await ctx.player.playAll([BaseItemDto(_item('a'))]);

      await ctx.say([_device(id: 's5')]);
      ctx.server.answers['POST /Sessions/s1/Playing/Pause'] = 404;
      await ctx.remote.pause();

      expect(ctx.server.requests.last.uri.path, '/Sessions/s5/Playing/Pause');
      expect(ctx.notices, isEmpty);
      expect(ctx.sut.current.value, isNotNull);
    });

    _check('waits a little for one that is gone, then plays here again and says so', (ctx) async {
      await ctx.choose();
      ctx.know([_device(isReachable: false)]);

      await ctx.time.pass(remoteAbsenceLimit - _second);
      expect(ctx.sut.current.value, isNotNull);

      await ctx.time.pass(_second * 4);
      expect(ctx.sut.current.value, isNull);
      expect(ctx.player.director, isNull);
      expect(ctx.notices, [RemotePlayerProblem.gone]);
    });

    _check('does not take a server that is silent for a device that is gone', (ctx) async {
      await ctx.choose();
      ctx.server.answers['GET /Sessions'] = const ServerUnreachable('');

      await ctx.time.pass(remoteAbsenceLimit * 2);

      expect(ctx.sut.current.value, isNotNull);
    });
  });

  group('what plays elsewhere', () {
    final playing = _device(item: _item('x'), play: {'PositionTicks': const Duration(minutes: 5).inTicks});

    _check('is found when somebody begins to look, and by what the server tells from then on', (ctx) async {
      ctx.know([playing]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();

      expect(ctx.elsewhere?.name, 'Bedroom');
      expect(ctx.elsewhere?.item?.id, 'x');
      expect(ctx.sut.current.value, isNull);
      expect(ctx.player.director, isNull);
      expect(ctx.server.to('/Sessions'), hasLength(1));

      await ctx.say([playing]);
      await ctx.time.pass(const Duration(minutes: 1));
      expect(ctx.server.to('/Sessions'), hasLength(1), reason: 'nobody asks in a circle');
      stop();
    });

    _check('comes with what the server tells, without a question', (ctx) async {
      ctx.know([]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();
      expect(ctx.elsewhere, isNull);

      await ctx.say([_device()]);
      expect(ctx.elsewhere, isNull);
      await ctx.say([playing]);
      expect(ctx.elsewhere?.item?.id, 'x');
      stop();
      expect(ctx.elsewhere, isNull);
      expect(ctx.subscriptions, ['SessionsStart', 'SessionsStop']);
    });

    for (final (what, device) in [
      ('of somebody else', _device(userId: 'u2', item: _item('x'))),
      ('that cannot be controlled', _device(isReachable: false, item: _item('x'))),
      ('that is this one', _device(deviceId: 'test', item: _item('x'))),
    ]) {
      _check('is no device $what', (ctx) async {
        ctx.know([device]);
        final stop = ctx.sut.elsewhere.watch();
        await ctx.time.settle();

        expect(ctx.elsewhere, isNull);
        stop();
      });
    }

    _check('goes once it stops there, but not between two episodes', (ctx) async {
      ctx.know([playing]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();

      await ctx.say([_device()]);
      await ctx.time.pass(_second);
      expect(ctx.elsewhere, isNotNull);
      await ctx.say([_device(item: _item('y'))]);
      expect(ctx.elsewhere?.item?.id, 'y');

      await ctx.say([_device()]);
      await ctx.time.pass(remoteGapLimit);
      expect(ctx.elsewhere, isNull);
      stop();
    });

    _check('stays the same one while another plays as well, and then is that', (ctx) async {
      final kitchen = _device(id: 's9', deviceId: 'kitchen', name: 'Kitchen', item: _item('y'));
      ctx.know([playing]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();

      await ctx.say([
        kitchen,
        _device(item: _item('x'), play: {'IsPaused': true}),
      ]);
      expect(ctx.elsewhere?.name, 'Bedroom');

      await ctx.say([kitchen, _device()]);
      await ctx.time.pass(remoteGapLimit);
      await ctx.say([kitchen, _device()]);
      expect(ctx.elsewhere?.name, 'Kitchen');
      stop();
    });

    _check('of two is the one that moves', (ctx) async {
      ctx.know([
        _device(item: _item('x'), play: {'IsPaused': true}),
        _device(id: 's9', deviceId: 'kitchen', name: 'Kitchen', item: _item('y')),
      ]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();

      expect(ctx.elsewhere?.name, 'Kitchen');
      stop();
    });

    _check('is told what to do, while everything else plays here', (ctx) async {
      ctx.know([playing]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();

      await ctx.elsewhere!.togglePause();
      await ctx.player.play(BaseItemDto(_item('b')));

      expect(ctx.server.to('/Sessions/s1/Playing/Pause'), hasLength(1));
      expect(ctx.elsewhere!.isPlaying, isFalse);
      expect(ctx.sentItems, isNull);
      stop();
    });

    _check('goes on here from the same place, and stops there', (ctx) async {
      final film = ctx.server.answers['GET /Items/e1']! as Map<String, Object?>;
      final watched = [
        _device(item: film, play: {'PositionTicks': (_second * 90).inTicks}),
      ];
      ctx.know(watched);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();
      await ctx.say(watched);
      await ctx.time.pass(_second * 10);

      ctx.server.answers['GET /Sessions'] = <Object>[];
      await ctx.sut.takeBack();
      await ctx.time.settle();

      expect(ctx.server.to('/Sessions/s1/Playing/Stop'), hasLength(1));
      expect(ctx.player.state.value.item?.id, 'e1');
      expect(ctx.player.playback.position.value, _second * 100);
      expect(ctx.elsewhere, isNull);
      stop();
    });

    _check('gives way to a device that is chosen, and is looked for again once that is left', (ctx) async {
      ctx.know([playing]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();

      await ctx.choose(playing);
      expect(ctx.elsewhere, isNull);
      expect(ctx.sut.controlled, ctx.remote);
      await ctx.say([playing]);
      expect(ctx.elsewhere, isNull);

      ctx.sut.release();
      await ctx.time.settle();
      expect(ctx.elsewhere?.item?.id, 'x');
      expect(ctx.sut.controlled, ctx.elsewhere);
      stop();
    });

    _check('stays without anything on for as long as somebody controls it', (ctx) async {
      ctx.know([playing]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();
      final letGo = ctx.sut.elsewhere.keep();

      await ctx.say([_device()]);
      await ctx.time.pass(remoteGapLimit);
      expect(ctx.elsewhere, isNotNull);
      expect(ctx.elsewhere!.item, isNull);

      letGo();
      expect(ctx.elsewhere, isNull);
      stop();
    });

    for (final isInUse in [true, false]) {
      _check('that vanishes ${isInUse ? 'is missed by whoever controls it' : 'goes without a word'}', (ctx) async {
        ctx.know([playing]);
        final stop = ctx.sut.elsewhere.watch();
        await ctx.time.settle();
        final letGo = isInUse ? ctx.sut.elsewhere.keep() : () {};

        ctx.know([]);
        await ctx.say([]);
        await ctx.time.pass(remoteAbsenceLimit + remoteLookInterval * 2);

        expect(ctx.elsewhere, isNull);
        expect(ctx.notices, isInUse ? [RemotePlayerProblem.gone] : isEmpty);
        letGo();
        stop();
      });
    }

    _check('is asked for again on a new line', (ctx) async {
      ctx.know([]);
      final stop = ctx.sut.elsewhere.watch();
      await ctx.time.settle();

      ctx.know([playing]);
      ctx.line.drop();
      ctx.line.open();
      await ctx.time.settle();

      expect(ctx.elsewhere?.item?.id, 'x');
      stop();
    });
  });

  _check('is told the newest text after the one that is on its way', (ctx) async {
    await ctx.choose();
    final answer = Completer<Object?>();
    ctx.server.answers['POST /Sessions/s1/Command'] = (ApiRequest _) => answer.future;

    final first = ctx.remote.type('b');
    unawaited(ctx.remote.type('bat'));
    unawaited(ctx.remote.type('batman'));
    await ctx.time.settle();
    expect(ctx.commands, hasLength(1));

    answer.complete(204);
    await first;
    await ctx.remote.type('');
    expect(
      [for (final command in ctx.commands) ((command! as Map<String, Object?>)['Arguments']! as Map)['String']],
      ['b', 'batman', ''],
    );
  });

  group('a wish', () {
    _check('shows at once, and stays until the device has done it', (ctx) async {
      await ctx.choose();
      await ctx.say([_device(item: _item('a'))]);

      await ctx.remote.pause();
      await ctx.say([_device(item: _item('a'))]);
      expect(ctx.remote.isPlaying, isFalse);

      await ctx.time.pass(remoteAnswerLimit);
      await ctx.say([_device(item: _item('a'))]);
      expect(ctx.remote.isPlaying, isTrue);
    });

    _check('to go elsewhere holds the time there meanwhile', (ctx) async {
      await ctx.choose();
      await ctx.say([_device(item: _item('a'))]);

      await ctx.remote.seekTo(const Duration(minutes: 10));
      await ctx.say([
        _device(item: _item('a'), play: {'PositionTicks': _second.inTicks}),
      ]);
      expect(ctx.remote.position, const Duration(minutes: 10));

      await ctx.say([
        _device(item: _item('a'), play: {'PositionTicks': const Duration(minutes: 10, seconds: 1).inTicks}),
      ]);
      expect(ctx.remote.position, const Duration(minutes: 10, seconds: 1));
      expect(
        ctx.server.to('/Sessions/s1/Playing/Seek').single.uri.query,
        'seekPositionTicks=${const Duration(minutes: 10).inTicks}',
      );
    });

    _check('for the next one goes to the next channel while a channel is on', (ctx) async {
      await ctx.choose();
      final channel = {..._item('a'), 'Type': 'TvChannel'};
      await ctx.say([
        {
          ..._device(item: channel),
          'SupportedCommands': ['ChannelUp'],
        },
      ]);

      await ctx.remote.next();
      await ctx.remote.previous();

      expect(ctx.commands.map((body) => (body! as Map<String, Object?>)['Name']), ['ChannelUp']);
      expect(ctx.server.to('/Sessions/s1/Playing/NextTrack'), isEmpty);
      expect(ctx.server.to('/Sessions/s1/Playing/PreviousTrack'), hasLength(1));
    });

    _check('that the device never did is taken back without another word from the server', (ctx) async {
      await ctx.choose();
      await ctx.say([
        _device(item: _item('a'), play: {'PositionTicks': (_second * 60).inTicks}),
      ]);

      await ctx.remote.pause();
      await ctx.time.pass(remoteSilenceLimit - _second);
      expect(ctx.remote.isPlaying, isFalse);
      await ctx.time.pass(_second * 2);

      expect(ctx.remote.isPlaying, isTrue);
      expect(ctx.remote.position, _second * 61 + remoteSilenceLimit);
    });

    _check('to go elsewhere that the device never did is taken back too', (ctx) async {
      await ctx.choose();
      await ctx.say([_device(item: _item('a'))]);

      await ctx.remote.seekTo(const Duration(minutes: 10));
      await ctx.time.pass(remoteSilenceLimit);

      expect(ctx.remote.position, remoteSilenceLimit);
    });

    _check('to play something that never starts is taken back', (ctx) async {
      await ctx.choose();
      await ctx.player.playAll([BaseItemDto(_item('a'))]);
      expect(ctx.remote.item!.id, 'a');

      await ctx.time.pass(_second);
      await ctx.say([_device()]);
      await ctx.time.pass(remoteStartLimit - _second * 2);
      expect(ctx.remote.item!.id, 'a');
      await ctx.time.pass(_second * 2);

      expect(ctx.remote.item, isNull);
    });

    _check('made on the way to a start changes nothing about the wait for it', (ctx) async {
      await ctx.choose();
      await ctx.player.playAll([BaseItemDto(_item('a'))]);

      await ctx.time.pass(_second);
      await ctx.remote.changeVolume(10);
      await ctx.time.pass(remoteStartLimit - _second * 2);
      expect(ctx.remote.item!.id, 'a');
      await ctx.time.pass(_second);

      expect(ctx.remote.item, isNull);
    });

    _check('to go elsewhere is taken back at once when the server says no', (ctx) async {
      ctx.server.answers['POST /Sessions/s1/Playing/Seek'] = 500;
      await ctx.choose();
      await ctx.say([_device(item: _item('a'))]);

      await ctx.remote.seekTo(const Duration(minutes: 10));

      expect(ctx.remote.position, Duration.zero);
    });

    _check('is forgotten when the server says no', (ctx) async {
      ctx.server.answers['POST /Sessions/s1/Playing/Pause'] = 500;
      await ctx.choose();
      await ctx.say([_device(item: _item('a'))]);

      await ctx.remote.pause();

      expect(ctx.remote.isPlaying, isTrue);
      expect(ctx.notices, [RemotePlayerProblem.failed]);
    });

    _check('to stop leaves nothing at once, whatever the server still says', (ctx) async {
      await ctx.choose();
      await ctx.say([_device(item: _item('a'))]);

      await ctx.remote.stop();
      await ctx.say([_device(item: _item('a'))]);
      expect(ctx.remote.item, isNull);

      await ctx.say([_device()]);
      await ctx.say([_device(item: _item('b'))]);
      expect(ctx.remote.item!.id, 'b');
    });

    _check('becomes a command, with everything in it as text', (ctx) async {
      await ctx.choose();
      final remote = ctx.remote;

      await remote.changeVolume(10);
      await remote.toggleMute();
      await remote.toggleMute();
      await remote.selectAudio(2);
      await remote.selectSubtitle(null);
      await remote.setRepeat(RepeatMode.repeatAll);
      await remote.setOrder(PlaybackOrder.shuffle);
      await remote.press(RemoteButton.left);
      await remote.open(Place.search);
      await remote.type('abc');
      await remote.tell('Dinner', title: 'From Zed');

      expect(ctx.commands, [
        {
          'Name': 'SetVolume',
          'Arguments': {'Volume': '60'},
        },
        {'Name': 'Mute', 'Arguments': <String, Object?>{}},
        {'Name': 'Unmute', 'Arguments': <String, Object?>{}},
        {
          'Name': 'SetAudioStreamIndex',
          'Arguments': {'Index': '2'},
        },
        {
          'Name': 'SetSubtitleStreamIndex',
          'Arguments': {'Index': '-1'},
        },
        {
          'Name': 'SetRepeatMode',
          'Arguments': {'RepeatMode': 'RepeatAll'},
        },
        {
          'Name': 'SetShuffleQueue',
          'Arguments': {'ShuffleMode': 'Shuffle'},
        },
        {'Name': 'MoveLeft', 'Arguments': <String, Object?>{}},
        {'Name': 'GoToSearch', 'Arguments': <String, Object?>{}},
        {
          'Name': 'SendString',
          'Arguments': {'String': 'abc'},
        },
        {
          'Name': 'DisplayMessage',
          'Arguments': {'Header': 'From Zed', 'Text': 'Dinner'},
        },
      ]);
    });
  });

  group('in a pocket', () {
    Map<String, Object?> episode(String id) => _item(id)..['Type'] = 'Episode';

    _check('the next episode may take its time, and is waited for only until somebody looks', (ctx) async {
      await ctx.choose(_device(item: episode('x')));
      ctx.sut.hide(isShown: true);

      await ctx.say([_device()]);
      await ctx.time.pass(remoteNextLimit - _second);
      expect((ctx.remote.item!.id, ctx.remote.isWaiting), ('x', true));
      await ctx.say([_device(item: episode('y'))]);
      expect((ctx.remote.item!.id, ctx.remote.isWaiting), ('y', false));

      await ctx.say([_device()]);
      await ctx.time.pass(remoteGapLimit * 2);
      ctx.sut.show();
      expect(ctx.sut.playing, isNotNull);
      await ctx.time.pass(remoteGapLimit);
      expect(ctx.sut.playing, isNull);
    });

    _check('what was sent there may take its time as well', (ctx) async {
      await ctx.choose();
      await ctx.player.play(BaseItemDto(_item('a')));
      ctx.sut.hide(isShown: true);

      await ctx.say([_device()]);
      await ctx.time.pass(remoteStartLimit * 3);
      expect((ctx.remote.item!.id, ctx.remote.isWaiting), ('a', true));
      await ctx.say([_device(item: _item('a'))]);
      expect((ctx.remote.item!.id, ctx.remote.isWaiting), ('a', false));
    });

    for (final (what, item, limit) in [
      ('a film', _item('x'), remoteGapLimit),
      ('an episode that nothing follows', episode('x'), remoteNextLimit),
    ]) {
      _check('$what is over after a while', (ctx) async {
        await ctx.choose(_device(item: item));
        ctx.sut.hide(isShown: true);

        await ctx.say([_device()]);
        await ctx.time.pass(limit - _second);
        expect(ctx.sut.playing, isNotNull);
        await ctx.time.pass(_second);
        expect(ctx.sut.playing, isNull);
      });
    }
  });

  group('while nobody sees the app', () {
    final told = _device(item: _item('x'));

    for (final isTold in [true, false]) {
      _check(
        'a device that ${isTold ? 'the server tells about' : 'it is asked after'} is left alone, and looked at once after that',
        (ctx) async {
          ctx.know([told]);
          await ctx.choose(told);
          isTold ? await ctx.say([told]) : null;

          ctx.sut.hide();
          final asked = ctx.server.to('/Sessions').length;
          isTold ? null : ctx.line.drop();
          await ctx.time.pass(remoteAbsenceLimit * 10);
          expect(ctx.server.to('/Sessions'), hasLength(asked));
          expect(ctx.subscriptions, isTold ? ['SessionsStart', 'SessionsStop'] : contains('SessionsStop'));

          ctx.know([_device(item: _item('y'))]);
          ctx.sut.show();
          await ctx.time.settle();
          expect(ctx.server.to('/Sessions'), hasLength(asked + 1));
          expect(ctx.remote.item?.id, 'y');
          expect(ctx.notices, isEmpty);
        },
      );
    }

    _check('nothing is said about one that was let go of', (ctx) async {
      await ctx.choose();
      ctx.sut.hide();
      ctx.sut.release();

      final asked = ctx.server.to('/Sessions').length;
      ctx.sut.show();
      await ctx.time.pass(remoteLookInterval * 2);

      expect(ctx.server.to('/Sessions'), hasLength(asked));
      expect(ctx.sut.current.value, isNull);
    });

    _check('one that has gone meanwhile is missed after that, but not at once', (ctx) async {
      ctx.know([told]);
      await ctx.choose(told);
      await ctx.time.pass(remoteLookInterval);
      ctx.sut.hide();
      ctx.know([]);
      await ctx.time.pass(remoteAbsenceLimit * 2);

      ctx.sut.show();
      await ctx.time.pass(remoteAbsenceLimit - remoteLookInterval);
      expect(ctx.notices, isEmpty);
      await ctx.time.pass(remoteLookInterval * 2);
      expect(ctx.notices, [RemotePlayerProblem.gone]);
    });
  });

  group('the queue there', () {
    _check('is shuffled before it is sent, from the chosen one on', (ctx) async {
      await ctx.choose();
      final items = [for (var i = 0; i < 40; i++) BaseItemDto(_item('$i'))];

      await ctx.player.playAll(items, start: 5, isShuffled: true);

      final ids = ctx.sentItems!['itemIds']!;
      expect(ids.first, '5');
      expect(ids.toSet(), {for (final item in items) item.id});
      expect(
        ids.skip(1),
        isNot([
          for (var i = 0; i < 40; i++)
            if (i != 5) '$i',
        ]),
      );
      expect(ctx.sentItems!['startIndex'], ['0']);
      expect(ctx.commands, isEmpty);
    });

    _check('is what was sent, where the server does not tell', (ctx) async {
      await ctx.choose();
      await ctx.player.playAll([BaseItemDto(_item('a')), BaseItemDto(_item('b'))]);

      await ctx.say([_device(item: _item('z'))]);
      expect(ctx.remote.item!.id, 'a');
      await ctx.say([_device(item: _item('a'))]);
      await ctx.say([_device(item: _item('b'))]);
      expect(ctx.remote.queue.value.items, hasLength(2));
      expect(ctx.remote.queue.value.index, 1);

      ctx.player.queue.addNext([BaseItemDto(_item('c'))]);
      await ctx.time.settle();
      expect(ctx.sentItems!['playCommand'], ['PlayNext']);

      await ctx.remote.jumpTo(2);
      expect(ctx.sentItems, containsPair('itemIds', ['a', 'b', 'c']));
      expect(ctx.sentItems, containsPair('startIndex', ['2']));
    });

    _check('is just what plays when someone else chose it', (ctx) async {
      await ctx.choose();
      await ctx.player.playAll([BaseItemDto(_item('a')), BaseItemDto(_item('b'))]);
      await ctx.time.pass(remoteStartLimit);

      await ctx.say([_device(item: _item('z'))]);

      expect([for (final item in ctx.remote.queue.value.items) item.id], ['z']);
    });

    _check('is what the server says, where it does, with names looked up once', (ctx) async {
      final device = _device(
        item: _item('b'),
        entryId: 'e2',
        queue: [
          {'Id': 'a', 'PlaylistItemId': 'e1'},
          {'Id': 'b', 'PlaylistItemId': 'e2'},
        ],
      );
      await ctx.choose(device);

      await ctx.say([device]);

      expect([for (final item in ctx.remote.queue.value.items) item.name], ['Film a', 'Film b']);
      expect(ctx.remote.queue.value.index, 1);
      expect(ctx.server.to('/Items'), hasLength(1));
    });

    _check('fills in what the device leaves out of the title that is on', (ctx) async {
      ctx.server.answers['GET /Items'] = {
        'Items': [
          {
            ..._item('b'),
            'Name': 'As the server has it',
            'ImageTags': {'Primary': 'cover'},
          },
        ],
      };
      final device = _device(
        item: _item('b'),
        entryId: 'e1',
        queue: [
          {'Id': 'b', 'PlaylistItemId': 'e1'},
        ],
      );
      await ctx.choose(device);
      expect(ctx.remote.item!.poster, isNotNull);

      await ctx.say([device]);

      expect(ctx.remote.item!.poster!.tag, 'cover');
      expect(ctx.remote.item!.name, 'Film b');
    });
  });

  group('coming back', () {
    _check('goes on here where it was there, and ends it there', (ctx) async {
      await ctx.choose();
      final film = ctx.server.answers['GET /Items/e1']! as Map<String, Object?>;
      await ctx.say([
        _device(
          item: film,
          play: {'PositionTicks': (_second * 90).inTicks, 'AudioStreamIndex': 2, 'SubtitleStreamIndex': 3},
        ),
      ]);

      await ctx.sut.takeBack();
      await ctx.time.settle();

      expect(ctx.server.to('/Sessions/s1/Playing/Stop'), hasLength(1));
      expect(ctx.sut.current.value, isNull);
      expect(ctx.player.state.value.item!.id, 'e1');
      expect(ctx.player.playback.position.value, _second * 90);
      expect(ctx.player.playback.state.value.audioIndex, 2);
      expect(ctx.player.playback.state.value.subtitleIndex, 3);
    });

    group('with a song', () {
      Map<String, Object?> song(int number) => {..._item('e$number'), 'Type': 'Audio', 'AlbumId': 'al1'};
      List<String?> queue(_Context ctx) => [for (final entry in ctx.player.queue.state.value.entries) entry.item.id];

      _check('goes on with the album where nobody knows what was to come', (ctx) async {
        ctx.server.answers['GET /Items'] = {
          'Items': [
            for (final number in [1, 2, 3, 4]) song(number),
          ],
        };
        ctx.know([
          _device(item: song(2), play: {'PositionTicks': (_second * 90).inTicks}),
        ]);
        final stop = ctx.sut.elsewhere.watch();
        await ctx.time.settle();

        await ctx.sut.takeBack();
        await ctx.time.settle();

        expect(queue(ctx), ['e2', 'e3', 'e4']);
        expect(ctx.player.state.value.item?.id, 'e2');
        expect(ctx.player.playback.position.value, _second * 90);
        stop();
      });

      _check('plays it alone when that is all there is', (ctx) async {
        ctx.know([
          _device(
            item: song(2),
            queue: [
              {'Id': 'e2', 'PlaylistItemId': 'q1'},
            ],
          ),
        ]);
        final stop = ctx.sut.elsewhere.watch();
        await ctx.time.settle();
        ctx.server.answers['GET /Items'] = (ApiRequest _) => fail('there is nothing more to find out');

        await ctx.sut.takeBack();
        await ctx.time.settle();

        expect(queue(ctx), ['e2']);
        stop();
      });

      _check('leaves what someone chose meanwhile alone, and plays on without an answer', (ctx) async {
        final answer = Completer<Object?>();
        ctx.server.answers['GET /Items'] = (ApiRequest _) => answer.future;
        ctx.know([_device(item: song(2))]);
        final stop = ctx.sut.elsewhere.watch();
        await ctx.time.settle();

        final back = ctx.sut.takeBack();
        await ctx.time.settle();
        expect(ctx.player.state.value.item?.id, 'e2');
        await ctx.player.playAll([BaseItemDto(song(3))]);
        answer.complete({
          'Items': [song(2), song(4)],
        });
        await back;

        expect(queue(ctx), ['e3']);
        stop();
      });

      _check('leaves it to a group what comes after it', (ctx) async {
        final group = ctx.player.director = _Group();
        ctx.know([_device(item: song(2))]);
        final stop = ctx.sut.elsewhere.watch();
        await ctx.time.settle();

        await ctx.sut.takeBack();
        await ctx.time.settle();

        expect(group.played, ['e2']);
        expect(queue(ctx), isEmpty);
        stop();
      });

      _check('plays it without the rest where that cannot be had', (ctx) async {
        ctx.know([_device(item: song(2))]);
        final stop = ctx.sut.elsewhere.watch();
        await ctx.time.settle();
        ctx.server.answers['GET /Items'] = 500;

        await ctx.sut.takeBack();

        expect(queue(ctx), ['e2']);
        expect(ctx.player.state.value.item?.id, 'e2');
        stop();
      });
    });
  });
}
