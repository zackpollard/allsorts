import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fake_time.dart';
import 'fakes.dart';
import 'playback_test.dart' show testCapabilities;

/// How many Mbit/s a line carries at a moment, in seconds.
typedef LineShape = double Function(double second);

/// What someone saw and paid for.
typedef LineReport = ({
  /// From asking for the film to its first picture.
  double start,

  /// How often the picture stood still because nothing was there to show, and for how many seconds.
  int stops,
  double stopped,

  /// How often the quality became another one, and for how many seconds the picture stood still or was gone for that.
  int changes,
  double changing,

  /// What an hour of watching like this costs, in GB, and what the picture had, in Mbit/s.
  double hour,
  double bitrate,
});

const _step = 0.1;
const _question = 8000.0;

/// How long a question is on its way there and back.
const _way = 0.06;

/// Long enough for the server to begin to convert, and how fast it then is.
const _warmUp = 1.2;
const _workSpeed = 4;
const _pieceLength = 3;

/// As in Video.kt.
const _ahead = 50.0;
const _enoughToStart = 1.0;
const _enoughToGoOn = 2.0;
const _opening = 0.15;

class _Load {
  _Load(this.left, this.beginsAt, this.onBits);

  double left;
  final double beginsAt;
  final void Function(double bits)? onBits;
  final done = Completer<void>();
}

/// The line itself. Everything that comes at the same time shares it.
class _Line {
  _Line(this.shape);

  final LineShape shape;
  final _loads = <_Load>[];
  double now = 0;
  double bits = 0;

  void step() {
    var room = shape(now) * 1000000 * _step;
    now += _step;
    while (room > 1) {
      final active = [
        for (final load in _loads)
          if (load.beginsAt <= now) load,
      ];
      if (active.isEmpty) {
        return;
      }

      final share = min(room / active.length, active.map((load) => load.left).reduce(min));
      room -= share * active.length;
      bits += share * active.length;
      for (final load in active) {
        load.left -= share;
        load.onBits?.call(share);
        if (load.left < 1) {
          _loads.remove(load);
          load.done.complete();
        }
      }
    }
  }

  Future<void> load(double bits, {void Function(double bits)? onBits, void Function(_Load load)? onBegin}) {
    final load = _Load(bits, now + _way, onBits);
    _loads.add(load);
    onBegin?.call(load);
    return load.done.future;
  }

  void drop(_Load load) => _loads.remove(load);
}

/// Hands out a film as it is, or in pieces that it makes when somebody asks for them.
class _Server implements ApiTransport {
  _Server(this.bench);

  final LineBench bench;
  final jobs = <String, ({int first, double at})>{};
  int _sessions = 0;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final size = request.uri.path == '/Playback/BitrateTest' ? int.parse(request.uri.queryParameters['size']!) : 0;
    await bench.line.load(_question + size * 8);
    return switch (request.uri.path) {
      '/System/Endpoint' => ApiResponse(200, {'IsInNetwork': bench.isAtHome}),
      '/Items/film' => ApiResponse(200, bench.film),
      '/Items/film/PlaybackInfo' => ApiResponse(200, _offer(request.body! as Map<String, Object?>)),
      _ => const ApiResponse(204),
    };
  }

  Map<String, Object?> _offer(Map<String, Object?> asked) {
    final most = asked['MaxStreamingBitrate']! as int;
    final isDirect = bench.filmBitrate <= most && asked['EnableDirectPlay'] == true;
    final session = 'session${++_sessions}';
    return {
      'PlaySessionId': session,
      'MediaSources': [
        {
          ...bench.source,
          'SupportsDirectPlay': isDirect,
          if (!isDirect)
            'TranscodingUrl': '/videos/film/main.m3u8?Session=$session&Bitrate=${min(most, bench.filmBitrate)}',
        },
      ],
    };
  }

  /// Completes when the piece is made. The server goes on from where it is when that is not far.
  Future<void> make(String session, int piece) async {
    final job = jobs[session];
    final now = bench.line.now;
    final made = job == null ? -1 : job.first + (now - job.at) * _workSpeed ~/ _pieceLength;
    if (job == null || piece < job.first || piece > made + 8) {
      jobs[session] = (first: piece, at: now + _warmUp);
    }
    final (:first, :at) = jobs[session]!;
    final left = at + (piece - first + 1) * _pieceLength / _workSpeed - now;
    if (left > 0) {
      await Future<void>.delayed(Duration(milliseconds: (left * 1000).round()));
    }
  }
}

class _Relay implements PlaylistRelay {
  _Relay(this.bench);

  final LineBench bench;

  @override
  Future<String> read(Uri uri, {Duration limit = playlistLimit}) async {
    await bench.line.load(_question * 4);
    return [
      '#EXTM3U',
      for (var piece = 0; piece < bench.length / _pieceLength; piece++) ...[
        '#EXTINF:$_pieceLength,',
        '$piece.ts${uri.hasQuery ? '?${uri.query}' : ''}',
      ],
      '#EXT-X-ENDLIST',
    ].join('\n');
  }

  @override
  Future<int?> getSize(Uri uri) async {
    await bench.server.make(uri.queryParameters['Session']!, int.parse(uri.pathSegments.last.split('.').first));
    await bench.line.load(_question);
    return 1;
  }

  @override
  Future<String?> readFrom(Uri uri, int from) async => null;

  @override
  Future<Uri> offer(Future<String> Function() list) async => throw const PlayerException('Not here');
}

class _Session implements PlayerSession {
  _Session(this.bench, this.uri);

  final LineBench bench;
  final Uri uri;
  final _events = StreamController<PlayerEvent>.broadcast(sync: true);
  double position = 0;
  double loadedTo = 0;
  bool isPlaying = false;
  bool isWaiting = false;
  bool isClosed = false;
  double? _filledFrom;
  int _fill = 0;
  _Load? _load;

  String? get _name => uri.queryParameters['Session'];
  bool get isConverted => _name != null;
  int get bitrate => isConverted ? int.parse(uri.queryParameters['Bitrate']!) : bench.filmBitrate;
  double get buffered => loadedTo - position;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) async {
    await _sleep(_opening);
    if (isConverted) {
      await bench.line.load(_question * 4);
    }
    await _go((start ?? Duration.zero).inMilliseconds / 1000);
  }

  @override
  Future<void> seek(Duration position) => _go(position.inMilliseconds / 1000);

  Future<void> _go(double place) async {
    if (_filledFrom != place) {
      position = loadedTo = _filledFrom = place;
      isWaiting = false;
      if (_load case final _Load load) {
        bench.line.drop(load);
      }
      unawaited(_keepFull(++_fill));
    }
    while (buffered < _enoughToStart && loadedTo < bench.length) {
      await _sleep(_step);
      if (isClosed) {
        throw const PlayerException('Closed');
      }
    }
  }

  Future<void> _keepFull(int fill) async {
    var next = isConverted ? position ~/ _pieceLength : 0;
    while (fill == _fill && loadedTo < bench.length) {
      if (buffered >= _ahead) {
        await _sleep(_step);
        continue;
      }

      if (isConverted) {
        await bench.server.make(_name!, next);
      }
      if (fill != _fill) {
        return;
      }

      final from = max(loadedTo, isConverted ? next * _pieceLength.toDouble() : loadedTo);
      final to = min(bench.length, isConverted ? (next + 1) * _pieceLength.toDouble() : from + 0.5);
      next++;
      final size = (to - from) * bitrate;
      await bench.line.load(
        size,
        onBegin: (load) => _load = load,
        onBits: (bits) => loadedTo += bits / size * (to - from),
      );
      loadedTo = fill == _fill ? to : loadedTo;
    }
  }

  void step() {
    if (!isPlaying) {
      return;
    }

    isWaiting = isWaiting ? buffered < _enoughToGoOn && loadedTo < bench.length : buffered < _step;
    if (!isWaiting) {
      position += _step;
      bench.watched += bitrate * _step;
    }
  }

  @override
  Future<void> play() async => isPlaying = true;

  @override
  Future<void> pause() async => isPlaying = false;

  @override
  Future<Duration> getPosition() async => Duration(milliseconds: (position * 1000).round());

  @override
  Future<Arrival> getArrival() async => Arrival(
    received: bench.line.bits ~/ 8,
    buffered: Duration(milliseconds: (buffered * 1000).round()),
  );

  @override
  Future<void> close() async {
    isClosed = true;
    isPlaying = false;
    _fill++;
    if (_load case final _Load load) {
      bench.line.drop(load);
    }
  }

  @override
  Future<bool> selectAudio(int? Function(int count) find) async => true;

  @override
  Future<bool> setSpeed(double speed) async => true;

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<ShownRange?> getShownRange() async => null;

  @override
  Future<PictureWork?> getPictureWork() async => null;
}

class _Player implements VideoPlayer {
  _Player(this.bench);

  final LineBench bench;
  _Session? current;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
  }) async => current = _Session(bench, uri);

  @override
  void setPictureShape(PictureShape shape) {}

  @override
  void rest() {}

  @override
  void expect(NextSong? next) {}
}

Future<void> _sleep(double seconds) => Future.delayed(Duration(milliseconds: (seconds * 1000).round()));

/// A film on its way over a line whose speed changes as told, in the time of a test: the line, a server that converts, a
/// player that loads ahead like the one of Android, and all that this app does in between.
class LineBench {
  LineBench(
    LineShape shape, {
    this.filmBitrate = 8000000,
    this.isAtHome = false,
    NetworkKind network = NetworkKind.costly,
    Map<String, String> chosen = const {},
  }) : line = _Line(shape),
       _network = FakeNetwork()..way.value = (kind: network, id: 'line'),
       _device = DevicePreferences(MemoryStore(chosen));

  final int filmBitrate;
  final bool isAtHome;
  final double length = 1200;
  final _Line line;
  final FakeNetwork _network;
  final DevicePreferences _device;
  final time = FakeTime();
  final logger = MemoryLogger();

  /// The bits of all that was on screen.
  double watched = 0;

  late final server = _Server(this);
  late final _player = _Player(this);
  late final QueuePlayer sut = _build();

  late final Map<String, Object?> source = {
    'Id': 'film',
    'Container': 'mkv',
    'Protocol': 'File',
    'RunTimeTicks': (length * 10000000).round(),
    'Bitrate': filmBitrate,
    'DefaultAudioStreamIndex': 1,
    'SupportsDirectPlay': true,
    'SupportsTranscoding': true,
    'MediaStreams': [
      {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'BitRate': filmBitrate},
      {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'BitRate': 128000},
    ],
  };
  late final Map<String, Object?> film = {
    'Id': 'film',
    'Type': 'Movie',
    'MediaType': 'Video',
    'RunTimeTicks': (length * 10000000).round(),
    'MediaSources': [source],
  };

  QueuePlayer _build() {
    final client = JellyfinClient(
      route: OneAddress(Uri.parse('http://server')),
      identity: const ClientIdentity(client: 'test', version: '1', device: 'test', deviceId: 'test'),
      transport: server,
      token: 'token',
    );
    final queue = PlayQueue();
    return QueuePlayer(
      queue: queue,
      library: Library(client: client, logger: logger),
      extras: VideoExtras(client: client, logger: logger),
      profile: Profile(client: client, logger: logger),
      connection: Connection(client: client, device: _device, logger: logger, network: _network, now: time.now),
      device: _device,
      person: PersonPreferences(MemoryStore(), 'p'),
      logger: logger,
      now: time.now,
      playback: Playback(
        client: client,
        player: _player,
        planner: PlaybackPlanner(
          client: client,
          findCapabilities: () => testCapabilities,
          device: _device,
          now: time.now,
        ),
        reporter: PlaybackReporter(client: client, logger: logger, queue: queue),
        files: FakeFiles(const {}),
        relay: _Relay(this),
        logger: logger,
        now: time.now,
      ),
    );
  }

  /// Watches for some minutes.
  Future<LineReport> watch({double minutes = 10}) => time.run(() async {
    final stops = <double>[];
    final changes = <double>[];
    double? start;
    var still = 0.0;
    var bitrate = 0;
    var before = 0.0;
    void end() {
      if (start == null) {
        start = still;
      } else if (bitrate != _player.current!.bitrate) {
        changes.add(still);
      } else if (still > 0) {
        stops.add(still);
      }
      still = 0;
      bitrate = _player.current!.bitrate;
    }

    unawaited(sut.play(BaseItemDto(film)));
    for (var step = 0; step < minutes * 60 / _step; step++) {
      await time.pass(const Duration(milliseconds: 100));
      line.step();
      _player.current?.step();
      if (step % 5 == 0) {
        unawaited(sut.tick());
      }
      await time.settle();
      final place = _player.current?.position ?? 0;
      final isMoving = (_player.current?.isPlaying ?? false) && !_player.current!.isWaiting && place != before;
      before = place;
      if (!isMoving) {
        still += _step;
      } else if (still > 0 || bitrate != _player.current!.bitrate) {
        end();
      }
    }
    if (still > 0) {
      stops.add(still);
    }
    unawaited(sut.stop());
    await time.pass(const Duration(seconds: 1));
    final seconds = _player.current!.position;
    return (
      start: start ?? double.infinity,
      stops: stops.length,
      stopped: stops.fold(0.0, (sum, stop) => sum + stop),
      changes: changes.length,
      changing: changes.fold(0.0, (sum, change) => sum + change),
      hour: line.bits / 8 / 1e9 / seconds * 3600,
      bitrate: watched / seconds / 1e6,
    );
  });
}

/// A cell that others are in too: another speed every few seconds, the same ones every time.
LineShape crowded(double least, double most, {int seed = 7}) {
  final random = Random(seed);
  final speeds = [for (var i = 0; i < 400; i++) least + (most - least) * pow(random.nextDouble(), 2)];
  return (second) => speeds[second ~/ 6 % speeds.length];
}

const minute = 60.0;

/// The lines that count, by what someone would call them.
final lines = <String, LineShape>{
  'fast': (_) => 40,
  'just enough': (_) => 3.6,
  'slow': (_) => 1.8,
  'gets slow after 2 minutes': (second) => second < 2 * minute ? 12 : 1.8,
  'gets fast after 2 minutes': (second) => second < 2 * minute ? 1.8 : 20,
  'gaps of 6 seconds twice a minute': (second) => second % 30 < 6 ? 0 : 10,
  'a tunnel of 20 seconds': (second) => second > 100 && second < 120 ? 0 : 10,
  'a tunnel soon after the start': (second) => second > 12 && second < 32 ? 0 : 10,
  'a crowded cell': crowded(0.4, 8),
  'to and fro every minute': (second) => second % 120 < 60 ? 6 : 2,
};

String describe(LineReport report) {
  final (:start, :stops, :stopped, :changes, :changing, :hour, :bitrate) = report;
  String show(double value, [int digits = 1]) => value.toStringAsFixed(digits).padLeft(6);
  return '${show(start)} | ${'$stops'.padLeft(3)} ${show(stopped)} | ${'$changes'.padLeft(3)} ${show(changing)} | '
      '${show(hour, 2)} | ${show(bitrate, 2)}';
}

/// `dart run test/line_bench.dart` prints what all of them do to a film.
Future<void> main() async {
  print('${''.padRight(34)} | starts | stands still | changes      | GB/h   | Mbit/s');
  for (final (name, network, film) in [
    ('mobile data, 8 Mbit/s', NetworkKind.costly, 8000000),
    ('mobile data, 20 Mbit/s', NetworkKind.costly, 20000000),
    ('away on Wi-Fi, 8 Mbit/s', NetworkKind.free, 8000000),
  ]) {
    print(name);
    for (final MapEntry(:key, :value) in lines.entries) {
      final report = await LineBench(value, network: network, filmBitrate: film).watch();
      print('  ${key.padRight(32)} | ${describe(report)}');
    }
  }
}
