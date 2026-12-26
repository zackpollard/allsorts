import 'dart:async';
import 'dart:convert';

import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import '../../cast/test/hex.dart';
import '../../cast/test/pretended_device.dart';
import '../../cast/test/pretended_jellyfin_page.dart';
import 'accounts_test.dart' show newAccount;
import 'fake_line.dart';
import 'fake_time.dart';
import 'fakes.dart';
import 'queue_player_test.dart' as queue;

const second = Duration(seconds: 1);
const minute = Duration(minutes: 1);

/// Can be read, and shows nothing.
const _proof = '12130a097369676e61747572651206646576696365';

const den = (id: 'den', name: 'Den', model: 'Chromecast', address: '192.168.1.7', port: 8009, hasPicture: true);
const kitchen = (id: 'kitchen', name: 'Kitchen', model: '', address: '192.168.1.8', port: 8009, hasPicture: true);

/// A speaker, which is where the kitchen is.
const speaker = (id: 'kitchen', name: 'Kitchen', model: '', address: '192.168.1.8', port: 8009, hasPicture: false);

Json newFilm(String id, {int minutes = 40, String type = 'Movie'}) => {
  'Id': id,
  'Name': 'Film $id',
  'Type': type,
  'MediaType': 'Video',
  'RunTimeTicks': Duration(minutes: minutes).inTicks,
  'MediaSources': [
    {
      'Id': id,
      'MediaStreams': [
        {'Type': 'Audio', 'Index': 1},
        {'Type': 'Audio', 'Index': 2},
        {'Type': 'Subtitle', 'Index': 3},
        {'Type': 'Subtitle', 'Index': 4, 'IsTextSubtitleStream': false},
      ],
    },
  ],
};

/// Comes as it is, and at once.
Json newSong(String id) => {
  'Id': id,
  'Name': 'Song $id',
  'Type': 'Audio',
  'MediaType': 'Audio',
  'RunTimeTicks': (minute * 3).inTicks,
  'MediaSources': [
    {
      'Id': id,
      'MediaStreams': [
        {'Type': 'Audio', 'Index': 0},
      ],
    },
  ],
};

/// Songs have names of their own, so that the page finds them with nothing but that.
Json newTitle(String id) => id.startsWith('song') ? newSong(id) : newFilm(id);

/// Nobody but this device gets to a server at `localhost`.
class _Ways implements Ways {
  @override
  String? findOwn({required String towards}) => null;

  @override
  Future<List<String>> lookUp(String name) async => [name == 'localhost' ? '127.0.0.1' : '192.168.1.2'];
}

/// The server as the page sees it. It plays the first tracks unless it is told which version is meant.
class _Shelf implements PretendedJellyfin {
  _Shelf(this._ctx, {required this.address, required this.token, required this.name});

  final CastContext _ctx;
  final Uri address;
  final String token;

  /// What the page calls the device.
  final String name;

  void _checkHere() =>
      _ctx.isCutOff || !_ctx.tokens.contains(token) ? throw const ServerUnreachable('not from there') : null;

  @override
  Future<Json> getItem(String id) async {
    _checkHere();
    await _ctx._answer();
    return newTitle(id);
  }

  @override
  Future<PretendedStream> open(
    String id, {
    required int from,
    required int? bitrate,
    String? source,
    int? audio,
    int? subtitle,
  }) async {
    if (_ctx.isStreamless) {
      throw const ServerUnreachable('gone');
    }

    _checkHere();
    await _ctx._answer();
    _ctx.bitrates.add(bitrate);
    final isMeant = source != null;
    final run = 'run-${++_ctx._runs}';
    final isSong = id.startsWith('song');
    if (!isSong) {
      _ctx.conversions.add(run);
      _ctx._waiting[run] = _ctx.waiting;
    }
    return (
      address: isSong
          ? '${address}Audio/$id/stream.mp3?mediaSourceId=$id&api_key=$token&static=true'
          : '${address}videos/$id/master.m3u8?DeviceId=${_idOf(name)}&ApiKey=$token',
      source: source ?? id,
      run: run,
      audio: isMeant ? audio ?? 1 : 1,
      subtitle: isMeant ? subtitle ?? -1 : -1,
    );
  }

  @override
  Future<void> load(PretendedStream stream, {required double from}) async {}

  @override
  Future<void> report(String what, Json state) async {
    await _ctx._wait(_ctx.reportTime);
    if (!_ctx.tokens.contains(token)) {
      _ctx.refusedReports++;
      return;
    }

    final run = state['PlaySessionId'];
    what == '/Stopped' ? await _ctx._endConversion(run) : _ctx._waiting.remove(run);
    _ctx._hearReport(what, state, device: _idOf(name));
  }

  @override
  void close() {}
}

/// What the server calls a device with the [name] from its page. When that finds no letter of ours in it, it says nothing,
/// and the server takes the device that has signed in.
String _idOf(String name) => switch (name.replaceAll(RegExp(r'[^\w\s]'), '')) {
  '' => 'test-cast-u1',
  final left => base64.encode(latin1.encode(left)),
};

/// Someone who plays on Chromecasts from here. The devices and the server only pretend, and so does the player.
class CastContext {
  CastContext(this.time) : playing = queue.TestContext(type: 'Movie') {
    server.answers.addAll({
      'GET /Users/Me': {
        'Id': 'u1',
        'Policy': {'SyncPlayAccess': 'CreateAndJoinGroups'},
      },
      'GET /Items': {
        'Items': [newFilm('a'), newFilm('b'), newFilm('c')],
      },
      'GET /Sessions': () => [
        for (final MapEntry(key: device, value: (:id, :until)) in _listed.entries)
          if (time.now().isBefore(until))
            {
              ..._describePage(device),
              'NowPlayingItem': {'Id': id},
            },
        if (converting case final Json made) {..._describePage(_idOf(den.name)), 'TranscodingInfo': made},
      ],
      'POST /QuickConnect/Initiate': () => {'Code': 'code', 'Secret': 'secret'},
      'POST /QuickConnect/Authorize': true,
      'POST /Users/AuthenticateWithQuickConnect': () {
        // The last one ends with the next.
        tokens.removeWhere((token) => token.startsWith('cast-token'));
        final token = 'cast-token-${++_signIns}';
        tokens.add(token);
        return {
          'AccessToken': token,
          'User': {'Id': 'u1'},
        };
      },
      'DELETE /Videos/ActiveEncodings': (ApiRequest request) =>
          _endConversion(request.uri.queryParameters['playSessionId']),
      'POST /Sessions/Playing/Stopped': (ApiRequest request) {
        // It ends what a page has on only for somebody with the name of that. This device has its own.
        final page = RegExp('Client="Chromecast".*DeviceId="([^"]*)"').firstMatch(request.headers['Authorization']!);
        if (page != null) {
          _hearReport('/Stopped', request.body! as Json, device: page[1]!);
        }
        return null;
      },
      'POST /Sessions/Logout': (ApiRequest request) {
        final token = RegExp('Token="([^"]*)"').firstMatch(request.headers['Authorization']!)![1]!;
        tokens.remove(token);
        ended.add(token);
        return null;
      },
    });
    devices = {
      for (final neighbour in [den, kitchen])
        neighbour.id:
            PretendedDevice(
                pages: {
                  for (final id in [jellyfinCastPage, 'theirs'])
                    id: () {
                      pages.add(page = newPage());
                      return page;
                    },
                  'other': () => PretendedGooglePage(),
                },
              )
              ..proof = hex(_proof)
              ..delay = const Duration(seconds: 2)
              ..endTime = const Duration(milliseconds: 100),
    };
    _start();
  }

  final FakeTime time;
  final queue.TestContext playing;
  final line = FakeLine();
  final store = MemoryStore();
  late final Map<String, PretendedDevice> devices;
  late RemoteDevices sut;
  late Casts casts;

  /// What it said, one after the other, such as `connecting` or `outOfReach!`.
  final news = <String>[];
  final notices = <RemotePlayerProblem>[];
  int starts = 0;

  /// How often the app tried to get one to a device.
  int lines = 0;

  /// Those that the server lets in.
  final tokens = {'t1'};
  final ended = <String>[];
  int _signIns = 0;

  /// Where films are, as the page has told the server.
  final places = <String, Duration>{};
  int refusedReports = 0;
  Duration reportTime = Duration.zero;

  /// How often the server was told that a title stops, by whomever.
  final stops = <String>[];

  /// What the server says is on, by the devices as it calls them. It ends by itself what it has heard nothing of for a while.
  final _listed = <String, ({String id, DateTime until})>{};
  static const _idleLimit = Duration(minutes: 10);

  static Json _describePage(String device) => {
    'Client': 'Chromecast',
    'ApplicationVersion': '1.3.2',
    'DeviceName': 'Chromecast',
    'DeviceId': device,
    'UserId': 'u1',
  };

  bool isListed([CastNeighbour device = den]) => _listed.containsKey(_idOf(device.name));

  /// The same person has [id] on in the kitchen, from another app.
  void playInKitchen(String id, {required Duration at}) =>
      _hearReport('/Progress', {'ItemId': id, 'PositionTicks': at.inTicks}, device: _idOf(kitchen.name));

  /// What the server converts, by the names that it gave to the plays.
  final conversions = <String>{};
  int _runs = 0;

  /// How many requests for the first of a film the server has got. It takes them one after the other, also those that the
  /// player has given up since, and each of them begins a conversion anew that has ended.
  int waiting = 3;

  /// What the server says of the conversion that the page waits for.
  Json? converting;
  final _waiting = <String, int>{};
  static const conversionRestart = Duration(milliseconds: 100);

  /// The server answers a stop only when what it converted is gone from its disk.
  static const conversionEnd = Duration(milliseconds: 1900);

  /// How long the server takes for each other question of the page.
  Duration answerTime = Duration.zero;
  final bitrates = <int?>[];

  /// The device does not get to the server. With [isStreamless] it only gets no film.
  bool isCutOff = false;
  bool isStreamless = false;

  ProofFinding finding = ProofFinding.genuine;
  int questions = 0;

  /// Whether they want any of it.
  final isOn = Observable(true);
  Object answer = true;
  int? bitrate;

  /// The page that the server wants to be there, if it names one.
  String? wantedPage;

  /// The one that came last, and all of them.
  late PretendedJellyfinPage page;
  final pages = <PretendedJellyfinPage>[];
  PretendedJellyfinPage Function() newPage = () => throw UnimplementedError();

  /// Takes only what a real server takes.
  void _hearReport(String what, Json state, {required String device}) {
    if (state case {'ItemId': final String id, 'PositionTicks': final int ticks} when id.isNotEmpty) {
      places[id] = ticks.ticks;
      if (what == '/Stopped') {
        stops.add(id);
        _listed.remove(device);
      } else {
        _listed[device] = (id: id, until: time.now().add(_idleLimit));
      }
      return;
    }

    throw RequestRejected(400, '/Sessions/Playing$what');
  }

  Future<void> _endConversion(Object? run) async {
    if (!conversions.remove(run)) {
      return;
    }

    // The first of them has begun it.
    if (_waiting[run] case final int left? when left > 1) {
      _waiting[run! as String] = left - 1;
      unawaited(Future<void>.delayed(conversionRestart, () => conversions.add(run as String)));
    }
    await Future<void>.delayed(conversionEnd);
  }

  Future<void> _answer() => _wait(answerTime);

  Future<void> _wait(Duration time) async => time > Duration.zero ? await Future<void>.delayed(time) : null;

  FakeServer get server => playing.server;

  QueuePlayer get player => playing.sut;

  RemotePlayer get remote => sut.current.value!;

  PretendedDevice get device => devices['den']!;

  /// What the pages were told, without the greeting of the player.
  List<String> get told => [
    for (final page in pages)
      for (final words in page.asked) words['command']! as String,
  ];

  Json get lastOptions => page.asked.last['options']! as Json;

  CastNews? get last => sut.casting.value;

  /// Why the last choice came to nothing.
  CastNews? missed;

  PretendedJellyfinPage makePage({
    Duration? wakes = const Duration(milliseconds: 15),
    int deaf = 0,
    Duration Function(int? bitrate)? takes,
    bool stopsAtOnce = false,
  }) {
    final page = PretendedJellyfinPage(
      open: ({required address, required token, required name}) =>
          _Shelf(this, address: address, token: token, name: name),
      now: time.now,
      wakes: wakes,
      deaf: deaf,
      stopsAtOnce: stopsAtOnce,
    );
    return page..takes = takes ?? page.takes;
  }

  /// The app begins anew, with what it has kept. Nothing on the devices changes.
  void restart({String address = 'http://server', String? token = 't1'}) {
    line.drop();
    _start(address: address, token: token);
  }

  void _start({String address = 'http://server', String? token = 't1'}) {
    final client = server.client(token: token, address: address);
    final account = newAccount().copyWith(token: () => token);
    final events = line.events(client);
    final library = Library(client: client, logger: playing.logger);
    Duration steady() => time.now().difference(DateTime.utc(2026));
    casts = Casts(
      isOn: isOn,
      client: client,
      account: account,
      signIn: CastSignIn(client: client, account: account, store: store, logger: playing.logger),
      address: CastAddress(ways: _Ways(), check: (address, {required id}) async => null),
      store: store,
      open: (device) async {
        lines++;
        return devices[device.id]!.connect();
      },
      check: (_) => finding,
      findBitrate: () async => bitrate,
      findPage: () => wantedPage,
      steady: steady,
      logger: playing.logger,
    );
    casts.news.listen(
      (last) => news.add(switch (last) {
        CastNews(:final trouble?) => '${trouble.name}!',
        CastNews(:final step?) => step.name,
        _ => '-',
      }),
    );
    sut = RemoteDevices(
      client: client,
      events: events,
      player: player,
      library: library,
      music: Music(client: client, library: library, logger: playing.logger, store: MemoryStore(), accountId: 'u1'),
      syncPlay: SyncPlay(
        client: client,
        events: events,
        player: player,
        library: library,
        profile: Profile(client: client, logger: playing.logger),
        settings: GroupSettings(MemoryStore()),
        steady: steady,
        logger: playing.logger,
      ),
      casts: casts,
      userId: 'u1',
      steady: steady,
      logger: playing.logger,
    );
    sut.notices.listen((notice) => notices.add(notice.problem));
    sut.started.listen((_) => starts++);
  }

  Future<bool> ask() async {
    questions++;
    return switch (answer) {
      final Completer<bool> later => later.future,
      final Object answer => answer as bool,
    };
  }

  /// Chooses a device, and says whether that worked.
  Future<bool> choose([CastNeighbour device = den, BaseItemDto? item]) async {
    final instead = item == null ? null : Instead(item, () => player.play(item));
    final DeviceChoice(:isMade, :news) = await sut.cast(device, mayTrust: ask, instead: instead);
    missed = news;
    return isMade;
  }

  /// The same, and waits until it is done.
  Future<bool> cast([CastNeighbour device = den]) async {
    final done = choose(device);
    await time.pass(const Duration(seconds: 5));
    return done;
  }

  /// Films [ids] on the device, from the one at [start], and time for them to move.
  Future<void> play(
    List<String> ids, {
    int start = 0,
    Duration from = Duration.zero,
    TrackChoice tracks = const TrackChoice(),
    Duration wait = const Duration(seconds: 4),
  }) async {
    unawaited(
      player.playAll([for (final id in ids) BaseItemDto(newTitle(id))], start: start, from: from, tracks: tracks),
    );
    await time.pass(wait);
  }

  /// What the device was asked to do by itself, such as `LAUNCH`.
  Iterable<String> deviceWords([String id = 'den']) => [
    for (final message in devices[id]!.asked)
      if (message.namespace == deviceNamespace) message.words!['type']! as String,
  ];
}

/// A test with [CastContext], after which nothing secret is in the log.
void check(String description, Future<void> Function(CastContext ctx) body) => test(description, () async {
  final time = FakeTime();
  await time.run(() async {
    final ctx = CastContext(time);
    ctx.newPage = ctx.makePage;
    ctx.sut.start();
    ctx.line.open();
    await time.settle();
    await body(ctx);
    ctx.sut.stop();
    ctx.line.drop();
    await time.pass(const Duration(seconds: 20));
    expect(ctx.pages.where((page) => page.isOn && page.isCovered), isEmpty);
    expect([
      ...ctx.playing.logger.notes,
      ...ctx.playing.logger.errors,
    ], everyElement(isNot(matches(r'token|192\.168|//server'))));
    expect(ctx.devices.values.map((device) => device.lines), everyElement(0));
    for (final device in ctx.devices.values) {
      device.leavePage();
    }
    expect(time.repeating, 0);
  });
});
