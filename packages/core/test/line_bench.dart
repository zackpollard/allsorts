import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fake_time.dart';
import 'fakes.dart';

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

/// The players that differ in how they come to another quality. All times are in seconds.
enum BenchPlayer {
  /// As in Video.kt. It goes over by itself.
  android(hasQualities: true),

  /// Is opened again.
  computer,

  /// The same, with what was measured of a TV on 25 December 2026, and of a server that somebody else keeps busy: 4 to 5
  /// seconds went by until it had made a piece, 0.4 until the player was closed, and the player loaded the first piece of
  /// the list before it went to the place it was sent to. It does not say what it has, only the TV what waits in its
  /// connections.
  samsung(
    beginsAnywhere: false,
    closing: 0.4,
    opening: 0.3,
    toStart: 3,
    toGoOn: 5,
    work: 4,
    room: (bytes: 46000000, length: Duration(seconds: 26), pieces: Duration(seconds: 19)),
  );

  const BenchPlayer({
    this.hasQualities = false,
    this.beginsAnywhere = true,
    this.closing = 0,
    this.opening = 0.15,
    this.toStart = 1,
    this.toGoOn = 2,
    this.work = 1.2,
    this.room,
  });

  final bool hasQualities;
  final bool beginsAnywhere;
  final double closing;
  final double opening;

  /// How much has to be there for the first picture, and after it ran dry or jumped.
  final double toStart;
  final double toGoOn;

  /// How long the server takes to begin to convert.
  final double work;

  /// Null for one that says itself how much it has.
  final PlayerRoom? room;
}

const _step = 0.1;
const _question = 8000.0;

/// How long a question is on its way there and back.
const _way = 0.06;

const _pieceLength = 3;

/// What each piece takes in the list of them, in bits.
const _entry = 850.0 * 8;

/// As in Video.kt.
const _ahead = 50.0;

/// What waits in a connection while the player has no room for it, in bits.
const _held = 1500000 * 8;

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

  /// For how long something was coming in.
  double busy = 0;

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

      final before = room;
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
      busy += (before - room) / (shape(now - _step) * 1000000);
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
  final requests = <ApiRequest>[];

  /// How fast it converts once it has begun.
  double pace = 4;
  int _sessions = 0;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    requests.add(request);
    final size = request.uri.path == '/Playback/BitrateTest' ? int.parse(request.uri.queryParameters['size']!) : 0;
    await bench.line.load(_question + size * 8);
    return switch (request.uri.path) {
      '/System/Endpoint' => ApiResponse(200, {'IsInNetwork': bench.isAtHome}),
      '/Items/first' || '/Items/second' => ApiResponse(200, bench.describeTitle(request.uri.pathSegments.last)),
      '/Items/first/PlaybackInfo' ||
      '/Items/second/PlaybackInfo' => ApiResponse(200, _offer(request.body! as Map<String, Object?>)),
      // It says no number any more once it is done.
      '/Sessions' => ApiResponse(200, [
        {
          'TranscodingInfo': {if (_made < bench.length) 'CompletionPercentage': _made / bench.length * 100},
        },
      ]),
      _ => const ApiResponse(204),
    };
  }

  /// Up to where it has the film in the quality that somebody asked for last.
  double get _made => switch (jobs.values.lastOrNull) {
    null => 0,
    (:final first, :final at) => min(bench.length, first * _pieceLength + max(0.0, bench.line.now - at) * pace),
  };

  Map<String, Object?> _offer(Map<String, Object?> asked) {
    final most = asked['MaxStreamingBitrate']! as int;
    final isDirect = bench.bitrate <= most && asked['EnableDirectPlay'] == true;
    if (!isDirect && !bench.canConvert) {
      return {'ErrorCode': 'NoCompatibleStream', 'MediaSources': <Object>[]};
    }

    final session = 'session${++_sessions}';
    return {
      'PlaySessionId': session,
      'MediaSources': [
        {
          ...bench.source,
          'SupportsDirectPlay': isDirect,
          if (!isDirect)
            'TranscodingUrl': '/videos/film/main.m3u8?Session=$session&Bitrate=${min(most, bench.bitrate)}',
        },
      ],
    };
  }

  /// Completes when the piece is made. The server goes on from where it is when that is not far.
  Future<void> make(String session, int piece) async {
    final job = jobs[session];
    final now = bench.line.now;
    final made = job == null ? -1 : job.first + (now - job.at) * pace ~/ _pieceLength;
    if (job == null || piece < job.first || piece > made + 8) {
      jobs[session] = (first: piece, at: now + bench.work);
    }
    final (:first, :at) = jobs[session]!;
    final left = at + (piece - first + 1) * _pieceLength / pace - now;
    if (left > 0) {
      await Future<void>.delayed(Duration(milliseconds: (left * 1000).round()));
    }
  }
}

class _Relay implements PlaylistRelay {
  _Relay(this.bench);

  final LineBench bench;

  /// What the player finds here, by its address.
  final _offered = <String, Future<String?> Function()>{};

  @override
  Future<String> read(Uri uri, {Duration limit = playlistLimit}) async {
    final count = (bench.length / _pieceLength).ceil();
    await bench.line.load(_question + _entry * count);
    return [
      '#EXTM3U',
      for (var piece = 0; piece < count; piece++) ...['#EXTINF:$_pieceLength,', '$piece.ts?${uri.query}'],
      '#EXT-X-ENDLIST',
    ].join('\n');
  }

  /// As the player does it, which asks the server itself for what is not here.
  Future<List<VideoPiece>> list(Uri uri) async => readPieces((await (_offered['$uri'] ?? () => read(uri))())!, of: uri);

  @override
  Future<int?> getSize(Uri uri) async {
    await bench.server.make(uri.queryParameters['Session']!, numberOf(uri));
    await bench.line.load(_question);
    return 1;
  }

  @override
  Future<String?> readFrom(Uri uri, int from) async => null;

  @override
  void hangUp() {}

  /// Whether it gets nothing beforehand.
  bool isBroken = false;

  @override
  Future<PieceAhead> fetch(Uri uri) async =>
      isBroken ? throw const PlayerException('Broken') : _here['${uri.replace(host: 'here')}'] = _Piece(bench, uri);

  /// The pieces that this device has fetched by itself.
  final _here = <String, _Piece>{};

  /// How many it has fetched.
  int get here => _here.length;

  _Piece? findHere(Uri? uri) => _here['$uri'];

  static int numberOf(Uri piece) => int.parse(piece.pathSegments.last.split('.').first);

  static Uri nameOf(int bitrate) => Uri.parse('http://here/$bitrate.m3u8');

  @override
  Future<Uri> offerQualities(List<int> bitrates, Future<String?> Function(int bitrate) read) async {
    _offered.addAll({for (final bitrate in bitrates) '${nameOf(bitrate)}': () => read(bitrate)});
    return nameOf(bitrates.first);
  }

  @override
  Future<Uri> offer(Future<String> Function() list) async {
    _offered['http://here/list.m3u8'] = list;
    return Uri.parse('http://here/list.m3u8');
  }
}

class _Piece implements PieceAhead {
  _Piece(this.bench, this.uri) {
    whole = _fetch();
  }

  final LineBench bench;
  final Uri uri;
  double _come = 0;
  _Load? _load;

  /// Null until the server has made it.
  double? size;

  @override
  late final Future<void> whole;

  @override
  Uri get address => uri.replace(host: 'here');

  @override
  int get received => _come ~/ 8;

  /// How much of it has come.
  double get share => size == null ? 0 : _come / size!;
  bool isWhole = false;

  @override
  void drop() => _load == null ? null : bench.line.drop(_load!);

  Future<void> _fetch() async {
    final asked = uri.queryParameters;
    await bench.server.make(asked['Session']!, _Relay.numberOf(uri));
    size = int.parse(asked['Bitrate']!) * _pieceLength * bench.findShare(_Relay.numberOf(uri) * _pieceLength * 1.0);
    await bench.line.load(size!, onBegin: (load) => _load = load, onBits: (bits) => _come += bits);
    isWhole = true;
  }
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
  bool _hasMoved = false;
  double _pieceFrom = 0;
  bool _isDropped = false;

  /// Null for a file as it is.
  List<VideoPiece>? _pieces;

  /// The quality it is to go on with.
  int? _wanted;
  double? _filledFrom;
  int _fill = 0;
  _Load? _load;

  bool get isConverted => _pieces != null;

  /// A list can begin later than the film.
  double get _length => min(bench.length, (_pieces?.length ?? double.infinity) * _pieceLength.toDouble());
  double get buffered => loadedTo - position;

  /// How many bits a second there are from each place on.
  final _rates = <(double from, int bitrate)>[];

  int get shownBitrate => _rates.lastWhere((rate) => rate.$1 <= position, orElse: () => (0, 0)).$2;

  @override
  Stream<PlayerEvent> get events => _events.stream;

  @override
  Future<void> prepare({Duration? start}) async {
    await _sleep(bench.player.opening);
    if (uri.path.endsWith('.m3u8')) {
      _pieces = await bench.relay.list(uri);
    }
    final place = bench.player.beginsAnywhere ? start ?? Duration.zero : Duration.zero;
    await _go(place.inMilliseconds / 1000, enough: bench.player.toStart);
  }

  /// One that says itself how much it has shows a picture with little.
  @override
  Future<void> seek(Duration position) => _go(
    position.inMilliseconds / 1000,
    enough: bench.player.room == null ? bench.player.toStart : bench.player.toGoOn,
  );

  Future<void> _go(double place, {required double enough}) async {
    if (_filledFrom != place) {
      position = loadedTo = _filledFrom = place;
      isWaiting = false;
      if (_load case final _Load load) {
        bench.line.drop(load);
      }
      unawaited(_keepFull(++_fill));
    }
    while (buffered < enough && loadedTo < _length) {
      await _sleep(_step);
      if (isClosed) {
        throw const PlayerException('Closed');
      }
    }
  }

  Future<void> _keepFull(int fill) async {
    var next = isConverted ? position ~/ _pieceLength : 0;
    while (fill == _fill && loadedTo < _length) {
      if (buffered >= _full) {
        await _sleep(_step);
        // Nothing is asked for again of a file, so the player of Android counts what is still under way.
        bench.line.busy += isConverted ? 0 : _step;
        continue;
      }

      if (_wanted case final int wanted) {
        _wanted = null;
        _pieces = await bench.relay.list(_Relay.nameOf(wanted));
      }
      final piece = _pieces?[next].uri;
      final asked = piece?.queryParameters;
      final here = bench.relay.findHere(piece);
      if (piece != null && here == null) {
        await bench.server.make(asked!['Session']!, _Relay.numberOf(piece));
      }
      if (fill != _fill) {
        return;
      }

      final rate = int.parse(asked?['Bitrate'] ?? uri.queryParameters['audioBitRate'] ?? '${bench.bitrate}');
      final from = max(loadedTo, isConverted ? next * _pieceLength.toDouble() : loadedTo);
      final to = min(_length, isConverted ? (next + 1) * _pieceLength.toDouble() : from + 0.5);
      next++;
      final size = (to - from) * rate * (isConverted ? bench.findShare(from) : 1);
      _pieceFrom = from;
      _rates
        ..removeWhere((rate) => rate.$1 >= from)
        ..add((from, rate));
      if (here == null) {
        await bench.line.load(
          size,
          onBegin: (load) => _load = load,
          onBits: (bits) => loadedTo += bits / size * (to - from),
        );
      }
      while (here != null && !here.isWhole && fill == _fill) {
        loadedTo = from + here.share * (to - from);
        await _sleep(_step);
      }
      if (_isDropped) {
        _isDropped = false;
        next--;
      } else {
        loadedTo = fill == _fill ? to : loadedTo;
      }
    }
  }

  /// How much it loads ahead. Of a piece it takes all, and what it has no room for of a file waits in the connection.
  double get _full => switch (bench.player.room) {
    null => _ahead,
    final room when isConverted => room.pieces.inSeconds.toDouble(),
    _ => _room + _held / bench.bitrate,
  };

  double get _room => min(bench.player.room!.length.inSeconds.toDouble(), bench.player.room!.bytes * 8 / bench.bitrate);

  void step() {
    if (!isPlaying) {
      return;
    }

    isWaiting = isWaiting
        ? buffered < bench.player.toGoOn && loadedTo < _length
        : buffered < _step && loadedTo < _length;
    if (position >= _length) {
      isPlaying = false;
      _events.add(const PlayerEnded());
    } else if (!isWaiting) {
      _hasMoved = true;
      position += _step;
      bench.watched += shownBitrate * _step;
    }
  }

  /// With less, the piece on its way starts again as the smaller one, unless some of it was seen already. As in Media3.
  @override
  Future<void> setBitrate(int bitrate) async {
    _wanted = bitrate;
    final isLess = bitrate < _rates.last.$2;
    if (_load case final _Load load when isLess && position < _pieceFrom && !load.done.isCompleted) {
      bench.line.drop(load);
      loadedTo = _pieceFrom;
      load.done.complete();
      _isDropped = true;
    }
  }

  @override
  Future<void> play() async => isPlaying = true;

  @override
  Future<void> pause() async => isPlaying = false;

  @override
  Future<Duration> getPosition() async =>
      Duration(milliseconds: ((position + (_hasMoved && _begins > 0 ? bench.findClock(_begins) : 0)) * 1000).round());

  /// Where in the film its list begins.
  double get _begins => switch (_pieces?.firstOrNull) {
    null => 0,
    final first => _Relay.numberOf(first.uri) * _pieceLength.toDouble(),
  };

  @override
  Future<Arrival> getArrival() async => bench.player.room == null
      ? Arrival(
          received: bench.line.bits ~/ 8,
          // Only the one of Android says so, and that one has qualities.
          busy: bench.player.hasQualities ? Duration(milliseconds: (bench.line.busy * 1000).round()) : null,
          buffered: Duration(milliseconds: (buffered * 1000).round()),
        )
      : Arrival(
          received: bench.line.bits ~/ 8,
          waiting: isConverted ? 0 : max(0, (buffered - _room) * bench.bitrate / 8).round(),
        );

  @override
  Future<void> close() async {
    isClosed = true;
    isPlaying = false;
    _fill++;
    if (_load case final _Load load) {
      bench.line.drop(load);
    }
    await _sleep(bench.closing);
    bench._player.count--;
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

  /// How many there are, also while they close, and how many there were at the most.
  int count = 0;
  int most = 0;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    most = max(most, ++count);
    return current = _Session(bench, uri);
  }

  @override
  void setPictureShape(PictureShape shape) {}

  @override
  void rest() {}

  @override
  void expect(NextSong? next) {}
}

Future<void> _sleep(double seconds) => Future.delayed(Duration(milliseconds: (seconds * 1000).round()));

/// As a player does it that knows only its list.
double countFromList(double second) => 0;

/// Two films or songs on their way over a line whose speed changes as told, in the time of a test: the line, a server that
/// converts, a player that loads ahead like the one of Android, and all that this app does in between.
class LineBench {
  LineBench(
    LineShape shape, {
    this.bitrate = 8000000,
    this.isAtHome = false,
    NetworkKind network = NetworkKind.costly,
    Map<String, String> chosen = const {},
    this.player = BenchPlayer.android,
    this.canConvert = true,
    this.isSong = false,
    this.isSoundAlone = false,
    this.findClock = countFromList,
    this.length = 1200,
    this.isListWhole = false,
    double? work,
  }) : work = work ?? player.work,
       line = _Line(shape),
       network = FakeNetwork()..way.value = (kind: network, id: 'line'),
       _device = DevicePreferences(MemoryStore(chosen));

  final int bitrate;
  bool isAtHome;
  final BenchPlayer player;

  /// Whether the player always gets the list of the whole film, as before version 0.1.2.
  final bool isListWhole;

  /// See [BenchPlayer.work].
  final double work;

  /// Whether the server does what it is asked for.
  final bool canConvert;
  final bool isSong;

  /// Whether nobody sees the picture.
  final bool isSoundAlone;

  /// What the player says once it plays, at the beginning of a list that begins at a place in the film.
  final double Function(double second) findClock;

  /// How many players there were at once.
  int get players => _player.most;

  /// How long the player takes to close.
  late double closing = player.closing;

  /// How much of its limit what the server converts has at a place. An encoder only keeps below that.
  double Function(double second) findShare = (_) => 1;

  /// Of a title, in seconds.
  final double length;
  final _Line line;
  final FakeNetwork network;
  final DevicePreferences _device;
  final time = FakeTime();
  final logger = MemoryLogger();

  /// The bits of all that was on screen.
  double watched = 0;

  late final server = _Server(this);
  late final profile = Profile(client: _client, logger: logger);
  late final relay = _Relay(this);
  late final _player = _Player(this);
  late final connection = Connection(client: _client, device: _device, logger: logger, network: network, now: time.now);
  late final QueuePlayer sut = _build();

  late final Map<String, Object?> source = {
    'Id': 'version',
    'Container': isSong ? 'flac' : 'mkv',
    'Protocol': 'File',
    'RunTimeTicks': (length * 10000000).round(),
    'Bitrate': bitrate,
    'DefaultAudioStreamIndex': 1,
    'SupportsDirectPlay': true,
    'SupportsTranscoding': true,
    'MediaStreams': [
      if (!isSong) {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'BitRate': bitrate},
      {'Type': 'Audio', 'Index': 1, 'Codec': isSong ? 'flac' : 'aac', 'Channels': 2},
    ],
  };

  Map<String, Object?> describeTitle(String id) => {
    'Id': id,
    'Type': isSong ? 'Audio' : 'Movie',
    'MediaType': isSong ? 'Audio' : 'Video',
    'RunTimeTicks': (length * 10000000).round(),
    'MediaSources': [source],
  };

  late final _client = JellyfinClient(
    route: OneAddress(Uri.parse('http://server')),
    identity: const ClientIdentity(client: 'test', version: '1', device: 'test', deviceId: 'test'),
    transport: server,
    token: 'token',
  );

  QueuePlayer _build() {
    final client = _client;
    final queue = PlayQueue();
    return QueuePlayer(
      queue: queue,
      library: Library(client: client, logger: logger),
      extras: VideoExtras(client: client, logger: logger),
      profile: profile,
      connection: connection,
      device: _device,
      person: PersonPreferences(MemoryStore(), 'p'),
      logger: logger,
      now: time.now,
      playback: Playback(
        client: client,
        player: _player,
        planner: PlaybackPlanner(
          client: client,
          findCapabilities: () => PlaybackCapabilities(
            containers: const ['mkv'],
            video: const [VideoSupport(codec: 'h264', maxLevel: 51)],
            audioCodecs: const ['aac'],
            segmentFormat: SegmentFormat.ts,
            segmentVideoCodecs: const ['h264'],
            segmentAudioCodecs: const ['aac'],
            hasQualities: player.hasQualities,
            beginsAnywhere: player.beginsAnywhere || isListWhole,
            room: player.room,
          ),
          device: _device,
          now: time.now,
        ),
        reporter: PlaybackReporter(client: client, logger: logger, queue: queue),
        files: FakeFiles(const {}),
        relay: relay,
        logger: logger,
        now: time.now,
      ),
    );
  }

  /// The device goes out to the server another way. How much comes in along it is up to the [LineShape].
  void leaveFor(NetworkKind kind, {String id = 'other line'}) {
    isAtHome = false;
    network.way.value = (kind: kind, id: id);
  }

  /// Watches for some minutes, [first] one title and then the other. [onStep] hears where in the time that is.
  Future<LineReport> watch({double minutes = 10, void Function(double second)? onStep}) => time.run(() async {
    final stops = <double>[];
    final changes = <double>[];
    final starts = <double>[];
    final titles = <String>[];
    var still = 0.0;
    var bitrate = 0;
    var before = 0.0;
    var seconds = 0.0;
    void end(String title, int shown) {
      if (titles.lastOrNull != title) {
        titles.add(title);
        starts.add(still);
      } else if (bitrate != shown) {
        changes.add(still);
      } else {
        stops.add(still);
      }
      still = 0;
      bitrate = shown;
    }

    final queue = [BaseItemDto(describeTitle('first')), BaseItemDto(describeTitle('second'))];
    unawaited(sut.playAll([for (final title in queue) isSoundAlone ? title.asSound : title]));
    Future<void> pass() {
      line.step();
      return time.pass(const Duration(milliseconds: 100));
    }

    for (var step = 0; step < minutes * 60 / _step; step++) {
      await pass();
      _player.current?.step();
      onStep?.call(step * _step);
      if (step % 5 == 0) {
        unawaited(sut.tick());
      }
      await time.settle();
      final session = _player.current;
      final isMoving = session != null && session.isPlaying && !session.isWaiting && session.position != before;
      before = session?.position ?? 0;
      if (!isMoving) {
        still += _step;
        continue;
      }

      seconds += _step;
      final title = sut.state.value.item!.id!;
      if (still > 0 || bitrate != session.shownBitrate || titles.lastOrNull != title) {
        end(title, session.shownBitrate);
      }
    }
    if (still > 0) {
      stops.add(still);
    }
    double sum(List<double> times) => times.fold(0, (sum, time) => sum + time);
    final report = (
      start: starts.firstOrNull ?? double.infinity,
      stops: stops.length,
      stopped: sum(stops),
      changes: changes.length,
      changing: sum(changes),
      hour: line.bits / 8 / 1e9 / seconds * 3600,
      bitrate: watched / seconds / 1e6,
    );
    // What the server is still told.
    unawaited(sut.stop());
    for (var step = 0; step < 10; step++) {
      await pass();
    }
    return report;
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
  'gaps of 6 seconds twice a minute': (second) => second % 30 >= 24 ? 0 : 10,
  'a tunnel of 20 seconds': (second) => second > 100 && second < 120 ? 0 : 10,
  'a tunnel soon after the start': (second) => second > 12 && second < 32 ? 0 : 10,
  'a crowded cell': crowded(0.4, 8),
  'to and fro every minute': (second) => second % 120 < 60 ? 6 : 2,
};

String show(double value, [int digits = 1]) => value.toStringAsFixed(digits).padLeft(6);

String describe(LineReport report) {
  final (:start, :stops, :stopped, :changes, :changing, :hour, :bitrate) = report;
  return '${show(start)} | ${'$stops'.padLeft(3)} ${show(stopped)} | ${'$changes'.padLeft(3)} ${show(changing)} | '
      '${show(hour, 2)} | ${show(bitrate, 2)}';
}

/// `dart run test/line_bench.dart` prints what all of them do to a film. With the name of a [BenchPlayer], it is that one.
Future<void> main(List<String> arguments) async {
  final player = BenchPlayer.values.where((player) => arguments.contains(player.name)).firstOrNull;
  print('${''.padRight(34)} | starts | stands still | changes      | GB/h   | Mbit/s');
  for (final (name, network, film) in [
    ('mobile data, a film of 8.2 Mbit/s', NetworkKind.costly, 8200000),
    ('away on Wi-Fi, a film of 8.2 Mbit/s', NetworkKind.free, 8200000),
    ('away on Wi-Fi, a film of 20 Mbit/s', NetworkKind.free, 20000000),
  ]) {
    print(name);
    Future<LineReport> watch(LineShape shape) =>
        LineBench(shape, network: network, bitrate: film, player: player ?? BenchPlayer.android).watch();
    for (final MapEntry(:key, :value) in lines.entries) {
      print('  ${key.padRight(32)} | ${describe(await watch(value))}');
    }
    // One of them is a matter of luck.
    final cells = [for (var seed = 1; seed <= 10; seed++) await watch(crowded(0.4, 8, seed: seed))];
    double average(num Function(LineReport report) value) =>
        cells.fold(0.0, (sum, report) => sum + value(report)) / cells.length;
    print(
      '  ${'ten crowded cells, on average'.padRight(32)} | ${show(average((cell) => cell.start))} | '
      '${average((cell) => cell.stops).toStringAsFixed(1)} ${show(average((cell) => cell.stopped))} | '
      '${average((cell) => cell.changes).toStringAsFixed(1)} ${show(average((cell) => cell.changing))} | '
      '${show(average((cell) => cell.hour), 2)} | ${show(average((cell) => cell.bitrate), 2)}',
    );
  }
}
