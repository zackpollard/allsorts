import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:client/app.dart';
import 'package:client/app_icon.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/button_tiles.dart';
import 'package:client/components/desk_text.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/input/back.dart';
import 'package:client/input/hands.dart';
import 'package:client/platform/platform.dart';
import 'package:client/running.dart';
import 'package:client/scope.dart';
import 'package:client/screens/action_sheet.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../../packages/core/test/fake_folder.dart';
import '../../../packages/core/test/fake_releases.dart';
import 'fingers.dart';

/// Answers by `METHOD /path`. Anything else is not found.
class FakeServer implements ApiTransport, FileReader {
  FakeServer(this.answers);

  final Map<String, Object?> answers;

  /// Files by their path. A file that is an [Exception] cannot be fetched, and one that is another reader comes from there.
  final files = <String, Object>{};
  final requests = <ApiRequest>[];

  /// Whether nobody gets there.
  bool isAway = false;

  /// Takes requests and never answers.
  bool isSilent = false;

  Iterable<ApiRequest> to(String path) => requests.where((request) => request.uri.path == path);

  @override
  bool isHere(Uri uri) => false;

  /// What was asked to change, as `METHOD /path?query`, without what players and pages report by themselves.
  List<String> get changes => [
    for (final ApiRequest(:method, :uri) in requests)
      if (method != 'GET' && !uri.path.startsWith('/Sessions') && !uri.path.endsWith('/PlaybackInfo'))
        '$method ${uri.path}${uri.hasQuery ? '?${Uri.decodeQueryComponent(uri.query)}' : ''}',
  ];

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    requests.add(request);
    if (isAway) {
      throw const ServerUnreachable('away');
    }

    if (isSilent) {
      await Completer<void>().future;
    }

    return switch (answers['${request.method} ${request.uri.path}']) {
      final Exception error => throw error,
      final int status => ApiResponse(status),
      final ApiResponse response => response,
      final Object? Function(ApiRequest) answer => switch (answer(request)) {
        final ApiResponse response => response,
        final Future<Object?> body => ApiResponse(200, await body),
        final Object? body => ApiResponse(200, body),
      },
      final Completer<Object?> held => ApiResponse(200, await held.future),
      null => const ApiResponse(404),
      final Object body => ApiResponse(200, body),
    };
  }

  @override
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  }) async => switch (switch (files[uri.path]) {
    final Future<Object> late => await late,
    final known => known,
  }) {
    final Exception error => throw error,
    final FileReader other => await other.read(uri, authorization: authorization, start: start, end: end),
    final Uint8List bytes => FilePart(
      bytes: Uint8List.sublistView(bytes, min(start, bytes.length), min(end, bytes.length)),
      start: start,
      total: bytes.length,
    ),
    _ => throw RequestRejected(404, uri.path),
  };
}

class MemoryStore implements KeyValueStore {
  final values = <String, String>{};

  /// What a slow disk is still busy with.
  Future<void> writing = Future.value();

  @override
  String? read(String key) => values[key];

  @override
  Future<void> write(String key, String? value) async => value == null ? values.remove(key) : values[key] = value;

  @override
  Future<void> removeAll(String prefix) async => values.removeWhere((key, _) => key.startsWith(prefix));

  @override
  Future<void> flush() => writing;
}

class MemoryLogger implements Logger {
  final lines = <String>[];
  final errors = <String>[];

  @override
  void debug(String message) => lines.add(message);

  @override
  void error(String message, [Object? error, StackTrace? stack]) => errors.add('$message: $error');
}

class FakeSession implements PlayerSession {
  FakeSession([this.uri]);

  /// What it plays.
  final Uri? uri;
  final log = <String>[];
  final sink = StreamController<PlayerEvent>.broadcast(sync: true);
  Duration position = Duration.zero;
  Arrival arrival = const Arrival();
  ShownRange? shown;
  PictureWork? work;
  bool canSetSpeed = true;
  bool canClose = true;

  /// The subtitles in its file, and those of them that somebody listens to, by their place.
  List<InnerTrack> inside = const [];
  final inner = <int, StreamController<List<InnerPiece>>>{};

  /// Until then it is still closing.
  Completer<void>? holdClose;

  @override
  Stream<PlayerEvent> get events => sink.stream;

  @override
  Future<void> prepare({Duration? start}) async {}

  @override
  Future<void> play() async => log.add('play');

  @override
  Future<void> pause() async => log.add('pause');

  @override
  Future<void> seek(Duration target) async {
    log.add('seek ${target.inSeconds}');
    position = target;
  }

  @override
  Future<List<InnerTrack>> listSubtitles() async => inside;

  @override
  Stream<List<InnerPiece>> readSubtitles(int place) => (inner[place] = StreamController(sync: true)).stream;

  @override
  Future<bool> selectAudio(int? Function(int count) find) async => true;

  @override
  Future<void> setBitrate(int bitrate) async => log.add('bitrate $bitrate');

  @override
  Future<void> setVolume(double volume) async => log.add('volume ${volume.toStringAsFixed(2)}');

  @override
  Future<bool> setSpeed(double speed) async {
    log.add('speed $speed');
    return canSetSpeed;
  }

  @override
  Future<Duration> getPosition() async => position;

  @override
  Future<ShownRange?> getShownRange() async => shown;

  @override
  Future<PictureWork?> getPictureWork() async => work;

  @override
  Future<Arrival> getArrival() async => arrival;

  @override
  Future<void> close() async {
    await holdClose?.future;
    canClose ? log.add('close') : throw const PlayerException('Stuck');
  }
}

class FakePlayer implements VideoPlayer {
  final sessions = <FakeSession>[];
  PictureShape shape = PictureShape.fit;

  /// How often it was told that nothing follows.
  int rests = 0;
  bool isMissing = false;

  /// The subtitles that it finds in every file.
  List<InnerTrack> inside = const [];

  @override
  void setPictureShape(PictureShape shape) => this.shape = shape;

  @override
  void rest() => rests++;

  @override
  void expect(NextSong? next) {}

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    if (isMissing) {
      throw const PlayerMissing();
    }

    sessions.add(FakeSession(uri)..inside = inside);
    return sessions.last;
  }
}

class FakeDeviceClock implements DeviceClock {
  FakeDeviceClock(this._now);

  final DateTime Function() _now;
  late final _start = _now();

  /// How far the time of day is off.
  Duration error = Duration.zero;
  String? timeZone;

  @override
  bool hasTimeZone = true;

  @override
  bool canSetTimeZone = true;

  @override
  DateTime now() => _now().add(error);

  @override
  Duration get uptime => _now().difference(_start);

  @override
  void setTimeZone(String? rule) => timeZone = rule;
}

/// Keeps nothing, so that every picture is asked for.
class FakePictures implements PictureStore {
  final dropped = <Uri>[];
  final removed = <String>[];
  KnownAddresses? Function(String serverId) addressesOf = (_) => null;

  @override
  Future<Uint8List> load(Uri uri, {required String serverId, bool isOutside = false, bool isKept = true}) =>
      (isOutside ? null : addressesOf(serverId))?.fetch(uri, _fetch) ?? _fetch(uri);

  static Future<Uint8List> _fetch(Uri uri) async {
    final client = debugNetworkImageHttpClientProvider?.call() ?? HttpClient();
    final response = await (await client.getUrl(uri)).close();
    return response.statusCode == HttpStatus.ok
        ? consolidateHttpClientResponseBytes(response)
        : throw NetworkImageLoadException(statusCode: response.statusCode, uri: uri);
  }

  @override
  Future<bool> drop(Uri uri, {required String serverId}) async {
    dropped.add(uri);
    return false;
  }

  @override
  Future<void> removeServer(String serverId) async => removed.add(serverId);
}

/// A car that believes everybody who asks.
class FakeCar implements Car {
  FakeCar(CarState state) : state = Observable(state);

  @override
  final Observable<CarState> state;

  @override
  void ask() => state.value = state.value == CarState.still ? CarState.parked : state.value;
}

/// Opens nothing, but remembers what it was asked for.
class FakeApps implements OtherApps {
  final opened = <Uri>[];
  bool canOpen = true;

  @override
  Future<bool> open(Uri page) async {
    opened.add(page);
    return canOpen;
  }
}

/// Shows nothing, but remembers what it was told.
class FakeControls implements MediaControls {
  final _requests = StreamController<ControlRequest>.broadcast(sync: true);
  NowPlaying? shown;
  int changes = 0;

  bool get isListenedTo => _requests.hasListener;

  void press(ControlRequest request) => _requests.add(request);

  @override
  Stream<ControlRequest> get requests => _requests.stream;

  @override
  bool showsQueue = false;

  @override
  bool showsOthers = false;

  @override
  Future<void> show(NowPlaying? playing) async {
    shown = playing;
    changes++;
  }
}

/// Asks when a test does, and remembers what it was told.
class FakeSystemPlayer implements SystemPlayer {
  /// All that was remembered, in order.
  final log = <PlayingTitle?>[];

  /// Each time that a video came or went.
  final videos = <bool>[];
  late Future<bool> Function() goOn;
  late Future<void> Function() rest;

  @override
  void answer({required Future<bool> Function() onGoOn, required Future<void> Function() onRest}) {
    goOn = onGoOn;
    rest = onRest;
  }

  @override
  Future<void> remember(PlayingTitle? title) async => log.add(title);

  @override
  Future<void> noteVideo({required bool isOn}) async => videos.add(isOn);
}

/// Asks when a test does, like a car, and remembers what it was told to ask for again.
class FakeTreeHost implements MediaTreeHost {
  late MediaTreeAnswers answers;
  final renewed = <String?>[];

  @override
  void answer(MediaTreeAnswers answers) => this.answers = answers;

  @override
  Future<void> renew(String? id) async => renewed.add(id);
}

/// Keeps titles in memory, and has their files from [source].
class FakeTitles implements TitleKeeping {
  static const ownPlace = TitlePlace(id: '', path: '/kept', free: 61000000000, total: 128000000000);

  FakeTitles({FakeSource? source}) : source = source ?? FakeSource({});

  final folder = MemoryFolder()..space = ownPlace.free;
  final FakeSource source;
  var places = const [ownPlace];
  bool isLineCostly = false;

  /// What the system was told.
  final told = <DownloadNews?>[];

  /// How often people were asked whether it may be shown.
  int asks = 0;
  final _placeChanges = StreamController<void>.broadcast(sync: true);
  final _pauses = StreamController<void>.broadcast(sync: true);

  void changePlaces(List<TitlePlace> places) {
    this.places = places;
    _placeChanges.add(null);
  }

  void pause() => _pauses.add(null);

  @override
  Stream<void> get placeChanges => _placeChanges.stream;

  @override
  Stream<void> get pauses => _pauses.stream;

  @override
  final isAskedFor = Observable(false);

  @override
  Future<List<TitlePlace>> findPlaces() async => places;

  @override
  DownloadFolder openFolder({required String Function() findChosen}) => folder;

  @override
  Fetcher openFetcher(DownloadFolder folder, {required DateTime Function() now}) =>
      PlainFetcher(folder: folder, source: source, logger: MemoryLogger(), now: now, isLineCostly: () => isLineCostly);

  @override
  Future<void> tell(DownloadNews? news) async => told.add(news);

  @override
  Future<void> askToShow() async => asks++;

  /// Whether the device starts the app for what some server has not heard, each time it was said.
  final waiting = <bool>[];
  final _wakes = StreamController<void>.broadcast(sync: true);

  void wake() => _wakes.add(null);

  @override
  Stream<void> get wakes => _wakes.stream;

  @override
  Future<void> tellWaiting({required bool isWaiting}) async => waiting.add(isWaiting);
}

class FakeFullScreen implements FullScreen {
  @override
  final isOn = Observable(false);

  @override
  Future<void> set({required bool isOn}) async => this.isOn.value = isOn;
}

/// Does what it is asked for, and remembers it.
class FakeScreenCare implements ScreenCare {
  @override
  final canTurn = Observable(true);

  ScreenTurn turned = ScreenTurn.free;
  bool hasBars = true;

  /// What the system shows without anybody asking.
  double usualBrightness = 0.5;
  double? brightness;

  @override
  FakeVolume? volume = FakeVolume();

  @override
  Future<void> turn(ScreenTurn turn) async => turned = turn;

  @override
  Future<void> showBars({required bool isOn}) async => hasBars = isOn;

  @override
  Future<double> getBrightness() async => brightness ?? usualBrightness;

  @override
  Future<void> setBrightness(double? brightness) async => this.brightness = brightness;
}

class FakeVolume implements DeviceVolume {
  double level = 0.5;

  @override
  bool lendsKeys = true;

  @override
  Future<double> get() async => level;

  @override
  Future<void> set(double volume) async => level = volume;
}

/// Sees what a test holds in front of it.
class FakeCodeReader implements CodeReader {
  bool mayLook = true;

  /// What somebody will say when asked.
  CameraAnswer answer = CameraAnswer.yes;

  /// The same, once they have thought about it.
  Future<CameraAnswer>? later;
  final quarters = Observable(1);

  /// How often the device had to ask, and how often its settings were opened.
  int questions = 0;
  int visits = 0;

  /// Holds the camera back until it is completed.
  Completer<void>? held;
  bool isBroken = false;
  void Function(String text)? _onCode;
  void Function()? _onEnd;

  bool get isOn => _onCode != null;

  void show(String text) => _onCode!(text);

  void end() {
    final onEnd = _onEnd!;
    unawaited(close());
    onEnd();
  }

  @override
  Future<bool> isAllowed() async => mayLook;

  @override
  Future<CameraAnswer> ask() async {
    questions++;
    answer = await (later ?? Future.value(answer));
    mayLook = answer == CameraAnswer.yes;
    return answer;
  }

  @override
  Future<void> openSettings() async => visits++;

  @override
  Future<CameraPicture> open({required void Function(String text) onCode, required void Function() onEnd}) async {
    _onCode = onCode;
    _onEnd = onEnd;
    await held?.future;
    if (isBroken || !isOn) {
      await close();
      throw const CameraFailure('Gone');
    }

    return CameraPicture(id: 7, size: const Size(1280, 720), quarters: quarters);
  }

  @override
  Future<void> close() async => _onCode = _onEnd = null;
}

/// Has the picture that a test says.
class FakePictureChooser implements PictureChooser {
  /// Null for someone who leaves without one.
  Uint8List? file;

  /// The same, once they have found it.
  Future<Uint8List?>? later;
  bool isBroken = false;

  @override
  bool hidesApp = true;

  /// How often somebody was asked, and what was made into files.
  int questions = 0;
  final packed = <Uint8List>[];

  @override
  Future<Uint8List?> choose() async {
    questions++;
    return isBroken ? throw const PictureFailure('Nothing shows pictures') : later ?? file;
  }

  @override
  Future<Uint8List> pack(Uint8List pixels, {required int side}) async {
    packed.add(pixels);
    return Uint8List.fromList([side ~/ 256]);
  }
}

/// Another app, which opens what a test says.
class FakeLinks implements AppLinks {
  /// What the app was opened with.
  String? first;
  void Function(String address)? open;

  @override
  Future<void> begin(void Function(String address) onOpen) async {
    open = onOpen;
    if (first case final String first) {
      onOpen(first);
    }
  }
}

class FakeSmallWindow implements SmallWindow {
  FakeSmallWindow({this.takesApp = true});

  @override
  final bool takesApp;

  @override
  final isOn = Observable(false);

  Size? offered;
  bool isAllowed = true;

  /// Set where it takes a moment until it is there.
  Completer<void>? start;

  @override
  Future<void> offer(Size? picture) async => offered = picture;

  @override
  Future<bool> enter() async {
    isOn.value = isAllowed;
    await start?.future;
    return isAllowed;
  }

  /// Someone goes to another app.
  void goAway() => isOn.value = isAllowed && offered != null;

  @override
  Future<void> leave() async => isOn.value = false;
}

class FakeMenus implements AppMenus {
  final sink = StreamController<MenuChoice>.broadcast(sync: true);
  Set<MenuChoice> offered = const {};

  @override
  Stream<MenuChoice> get chosen => sink.stream;

  @override
  void offer(Set<MenuChoice> choices) => offered = choices;
}

class FakeIconChoice implements IconChoice {
  FakeIconChoice({this.reach = IconReach.everywhere});

  /// Whether the device refuses.
  bool isBroken = false;

  @override
  final IconReach reach;

  @override
  final Observable<AppIcon?> icon = Observable(null);

  @override
  Future<bool> choose(AppIcon icon) async {
    if (!isBroken) {
      this.icon.value = icon;
    }
    return !isBroken;
  }
}

class FakeSleep implements SleepWatch {
  late Future<void> Function() fallAsleep;
  late void Function() wakeUp;

  @override
  void Function() listen({required Future<void> Function() onSleep, required void Function() onWake}) {
    fallAsleep = onSleep;
    wakeUp = onWake;
    return () {};
  }
}

class FakeNetwork implements Network {
  @override
  final Observable<NetworkWay> way = Observable(const (kind: NetworkKind.free, id: 'home'));
}

/// Chromecasts and speakers that come and go as a test says.
class FakeCastSearch implements CastSearch {
  final _listeners = <MultiStreamController<List<CastNeighbour>>>{};
  List<CastNeighbour>? _there;
  SearchRefused? _refusal;

  bool get isRunning => _listeners.isNotEmpty;

  /// Until then it is as if the owner of the device were still being asked.
  void show(List<CastNeighbour> there) {
    _there = there;
    _refusal = null;
    _listeners.forEach(_tell);
  }

  void refuse(SearchRefused refusal) {
    _refusal = refusal;
    _listeners.forEach(_tell);
  }

  @override
  Stream<List<CastNeighbour>> search() => Stream.multi((listener) {
    _listeners.add(listener..onCancel = () => _listeners.remove(listener));
    _tell(listener);
  });

  void _tell(MultiStreamController<List<CastNeighbour>> listener) {
    if (_refusal case final SearchRefused refusal) {
      listener.addError(refusal);
    } else if (_there case final List<CastNeighbour> there) {
      listener.add(there);
    }
  }
}

class FakePlatform implements ClientPlatform, ServerDiscovery {
  FakePlatform({this.nearby = const [], DateTime Function() now = DateTime.now}) : clock = FakeDeviceClock(now);

  /// Who answers a search that begins from now on.
  List<DiscoveredServer> nearby;

  /// Set where the device does not let the app look for them.
  SearchRefused? refusal;
  int searches = 0;
  int exits = 0;

  @override
  final FakeDeviceClock clock;

  final pictures = FakePictures();

  @override
  PictureStore openPictures(
    DateTime Function() now, {
    required KnownAddresses? Function(String serverId) addressesOf,
  }) => pictures..addressesOf = addressesOf;

  @override
  final FakePlayer player = FakePlayer();

  @override
  final MemoryStore store = MemoryStore();

  @override
  String get deviceName => 'Test TV';

  @override
  String get software => '1';

  @override
  DeviceUse use = DeviceUse.shared;

  @override
  WhileHidden whileHidden = WhileHidden.nothing;

  @override
  Observable<bool>? hasWindow;

  @override
  FakeSleep? sleep;

  @override
  bool isNear = false;

  @override
  bool isPointedAt = false;

  @override
  bool hasTextInput = false;

  @override
  bool hasKeysOfComposing = true;

  @override
  bool hasVolume = false;

  @override
  bool get needsScreensaver => !isNear || (fullScreen?.isOn.value ?? false);

  @override
  BackAtStart backAtStart = BackAtStart.asks;

  @override
  final Observable<AtHand> atHand = Observable(nothingInHand);

  @override
  final Observable<Rect?> windowButtons = Observable(null);

  @override
  FullScreen? fullScreen;

  @override
  FakeScreenCare? screenCare;

  @override
  FakeSmallWindow? smallWindow;

  @override
  FakeMenus? menus;

  @override
  FakeIconChoice? iconChoice;

  @override
  int get pictureMemory => 80 << 20;

  /// What the screen shows.
  List<VideoRangeType> hdr = const [];
  bool hasScreenRates = false;

  List<String> containers = const ['mkv'];
  List<String> videoCodecs = const ['h264'];

  /// Those that it plays in what a server sends.
  List<String> segmentCodecs = const ['h264'];

  @override
  PlaybackCapabilities get capabilities => PlaybackCapabilities(
    containers: containers,
    video: [for (final codec in videoCodecs) VideoSupport(codec: codec)],
    audioCodecs: const ['aac'],
    segmentFormat: segmentCodecs.length == 1 ? SegmentFormat.ts : SegmentFormat.fmp4,
    segmentVideoCodecs: segmentCodecs,
    segmentAudioCodecs: const ['aac'],
    speeds: const [0.5, 1, 1.5, 2],
    pictureShapes: PictureShape.values,
    hdr: hdr,
    hasScreenRates: hasScreenRates,
  );

  @override
  PlaylistRelay? relay;

  @override
  ServerDiscovery get discovery => this;

  @override
  FakeCastSearch? castSearch;

  @override
  FakeCodeReader? codeReader;

  @override
  FakePictureChooser? pictureChooser;

  @override
  FakeLinks? links;

  @override
  FakeNetwork? network;

  @override
  FakeApps? otherApps;

  @override
  FakeControls? mediaControls;

  @override
  FakeSystemPlayer? systemPlayer;

  @override
  FakeTreeHost? mediaTree;

  /// Set before the start, or else nobody takes anything along, also on a phone.
  @override
  FakeTitles? titles;

  @override
  FakeCar? car;

  @override
  Observable<bool>? hasSoundOutput;

  @override
  Stream<DiscoveredServer> search() async* {
    searches++;
    if (refusal case final SearchRefused refusal) {
      throw refusal;
    }

    for (final server in nearby) {
      yield server;
    }
  }

  @override
  Widget buildVideo(BuildContext context) => const SizedBox.expand(key: ValueKey('video'));

  bool isScreenKeptOn = false;

  @override
  Future<void> keepScreenOn({required bool isOn}) async => isScreenKeptOn = isOn;

  @override
  bool screensaverHidesApp = false;

  @override
  bool? isComingBack;

  @override
  Future<void> exit() async => exits++;

  VersionWay? versionWay;

  @override
  Future<VersionWay?> findVersionWay() async => versionWay;
}

extension PretendHand on FakePlatform {
  /// A phone or a tablet, by the size of its [screen].
  void takeInHand(Size screen) {
    final isTablet = screen.shortestSide >= 600;
    thisDevice = isTablet ? DeviceKind.tablet : DeviceKind.phone;
    use = DeviceUse.carried;
    screenCare = FakeScreenCare()..canTurn.value = !isTablet;
    smallWindow = FakeSmallWindow();
    systemPlayer = FakeSystemPlayer();
    mediaTree = FakeTreeHost();
    whileHidden = WhileHidden.music;
    atHand.value = inHand;
    backAtStart = BackAtStart.hides;
  }
}

/// As on a Mac, where the app goes on without its window.
extension PretendWindow on FakePlatform {
  void setWindow({required bool isThere}) {
    whileHidden = isThere ? WhileHidden.everything : WhileHidden.music;
    (hasWindow ??= Observable(true)).value = isThere;
  }
}

/// The line to the server. Tests send events with [emit].
class FakeSocket implements ApiSocketConnector, ApiSocket {
  StreamController<Object?> _incoming = StreamController();
  final sent = <Object>[];
  bool isOpen = false;

  void emit(SessionMessageType type, [Object? data]) => _incoming.add({'MessageType': type.value, 'Data': data});

  /// Ends the line from the server's side.
  void hangUp() => unawaited(_incoming.close());

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    _incoming = StreamController();
    isOpen = true;
    return this;
  }

  @override
  Stream<Object?> get messages => _incoming.stream;

  @override
  void send(Object message) => sent.add(message);

  @override
  Future<void> close() async {
    isOpen = false;
    unawaited(_incoming.close());
  }
}

/// Answers every request for a picture with a small one, and remembers which were asked for.
/// Decoding is real work outside the test's clock, so give it time with [TestContext.settlePictures].
class PictureServer implements HttpClient {
  static final _picture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAIAAADwyuo0AAAAEElEQVR4nGMwSJgARwzIHAByGgkBW9L7BQAAAABJRU5ErkJggg==',
  );

  final requests = <Uri>[];
  bool isDown = false;

  /// Takes requests and never answers.
  bool isSilent = false;

  /// Where it does so.
  String? silentHost;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    if (isDown) {
      throw const SocketException('');
    }

    if (isSilent || url.host == silentHost) {
      await Completer<void>().future;
    }

    return _PictureRequest();
  }

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

class _PictureRequest implements HttpClientRequest {
  @override
  Future<HttpClientResponse> close() async => _PictureResponse();

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

class _PictureResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  int get statusCode => 200;

  @override
  int get contentLength => PictureServer._picture.length;

  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(PictureServer._picture).listen(onData, onError: onError, onDone: onDone);

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

class TestContext {
  /// Signs in and opens the page of this item, from what is new on the home screen.
  static Future<TestContext> onPageOf(
    WidgetTester tester,
    Map<String, Object?> item, [
    Map<String, Object?> answers = const {},
    void Function(PersonPreferences person)? prefer,
  ]) async {
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [item],
      'GET /Items/${item['Id']}': item,
      ...answers,
    });
    prefer?.call(PersonPreferences(ctx.platform.store, 's1/u1'));
    await ctx.start();
    await ctx.press([down, select]);
    return ctx;
  }

  TestContext(this.tester, Map<String, Object?> answers, {List<DiscoveredServer> nearby = const []})
    : server = FakeServer({...defaultAnswers, ...answers}),
      platform = FakePlatform(nearby: nearby, now: () => testNow(tester));

  final WidgetTester tester;
  final FakeServer server;
  final FakePlatform platform;
  final logger = MemoryLogger();
  final journal = Journal();
  final socket = FakeSocket();

  /// Set before the start, or else nobody hears of new versions.
  FakeReleases? releases;

  /// Set before the start, or else nothing plays on Chromecasts from here.
  CastReach? castReach;
  late final services = Services(
    platform: platform,
    logger: logger,
    journal: journal,
    transport: server,
    socketConnector: socket,
    files: server,
    releases: releases,
    castReach: castReach,
    createClient: (route, {token}) => JellyfinClient(
      route: route,
      identity: const ClientIdentity(client: 'test', version: '1', device: 'test', deviceId: 'test'),
      transport: server,
      token: token,
    ),
  );

  /// What goes on without a page, from [begin] to [finish].
  Running? running;

  /// Where the server of whoever is signed in is taken to be.
  String get serverAddress => '${services.accounts.addressesOf('s1')?.address}';

  /// With a [window] it is a computer on a desk, with a [phone] one in a hand, or a tablet, and otherwise a TV, whose
  /// remote may point at it, see [FakePlatform.isPointedAt]. Of the device,
  /// [edges] is what the system has in front of the app, and [textScale] how much larger it wants its texts.
  Future<void> start({
    bool isSignedIn = true,
    Size? window,
    Size? phone,
    EdgeInsets edges = EdgeInsets.zero,
    double textScale = 1,
  }) async {
    await begin(isSignedIn: isSignedIn, window: window, phone: phone);
    if (phone != null) {
      setDevice(tester, edges: edges, textScale: textScale);
    }
    await openApp();
  }

  /// The program without a page, as when a car asks a phone for something.
  Future<void> begin({bool isSignedIn = true, Size? window, Size? phone}) async {
    final near = window ?? phone;
    platform
      ..isNear = near != null
      ..hasTextInput = near != null
      ..hasVolume = window != null
      ..backAtStart = near == null ? platform.backAtStart : BackAtStart.nothing
      ..use = DeviceUse.shared
      ..fullScreen = window == null ? null : FakeFullScreen();
    thisDevice = near == null ? DeviceKind.tv : DeviceKind.computer;
    platform.atHand.value = near == null ? nothingInHand : onDesk;
    if (phone != null) {
      platform.takeInHand(phone);
    }
    tester.view
      ..physicalSize = near ?? const Size(1920, 1080)
      ..devicePixelRatio = near == null ? 1.6 : 1;
    tester.platformDispatcher.localeTestValue = const Locale('en', 'GB');
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.runAsync(loadRealText);
    if (isSignedIn) {
      await services.accounts.signIn(
        Account(serverId: 's1', serverName: 'Home', userId: 'u1', userName: 'Zed', token: 't1'),
        address: Uri.parse('http://server'),
      );
    }
    running = Running(services);
  }

  /// Shows what goes on.
  Future<void> openApp() async {
    await tester.pumpWidget(ClientApp(running: running!));
    await settle();
  }

  /// The test font is far wider than ours, which would report overflows that do not exist.
  static Future<void> loadRealText() async {
    await loadStrings();
    for (final (family, file) in [('Atkinson Hyperlegible Next', 'AtkinsonHyperlegibleNext'), ('Figtree', 'Figtree')]) {
      await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();
    }
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  }

  /// Saves what is on screen, to look at while working: `SHOTS=<folder> flutter test`. Otherwise does nothing.
  Future<void> shoot(String name) async {
    final folder = Platform.environment['SHOTS'];
    if (folder == null) {
      return;
    }

    await tester.runAsync(() => saveScreen('$folder/$name.png'));
  }

  /// The brightest pixel that is drawn in a part of the screen. Clear where nothing is.
  Future<Color> brightestIn(Rect area) async {
    final boundary = rootBoundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final (image, bytes) = (await tester.runAsync(() async {
      final image = await boundary.toImage();
      return (image, (await image.toByteData(format: ImageByteFormat.rawStraightRgba))!);
    }))!;
    var brightest = const Color(0x00000000);
    for (var y = area.top.ceil(); y < min(area.bottom.floor(), image.height); y++) {
      for (var x = area.left.ceil(); x < min(area.right.floor(), image.width); x++) {
        final at = (y * image.width + x) * 4;
        final pixel = Color.fromARGB(
          bytes.getUint8(at + 3),
          bytes.getUint8(at),
          bytes.getUint8(at + 1),
          bytes.getUint8(at + 2),
        );
        if (pixel.a > 0 && (brightest.a == 0 || pixel.computeLuminance() > brightest.computeLuminance())) {
          brightest = pixel;
        }
      }
    }
    return brightest;
  }

  Session get session => running!.session.value!;

  late final Fingers fingers = Fingers(tester);

  /// Plays something without looking for it first.
  Future<void> play(Map<String, Object?> item, {Duration from = Duration.zero}) async {
    server.answers.putIfAbsent('GET /Items/${item['Id']}', () => item);
    unawaited(session.player.play(BaseItemDto(item), from: from));
    await settle();
  }

  /// Long enough for the delays in our own code, without waiting for endless spinners.
  Future<void> settle([Duration duration = const Duration(seconds: 1)]) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(duration ~/ 10);
    }
  }

  /// Lets what the app tells itself arrive, such as [goBack]. That is outside the test's clock.
  Future<void> settleMessages() => tester.runAsync(() => Future<void>.delayed(Duration.zero));

  /// Makes pictures load in this test. Otherwise they all fail.
  PictureServer servePictures() {
    final pictures = PictureServer();
    debugNetworkImageHttpClientProvider = () => pictures;
    addTearDown(() {
      debugNetworkImageHttpClientProvider = null;
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    });
    return pictures;
  }

  /// The server also answers at [address], and goes on doing so when it falls silent at a host.
  Future<void> addAddress(String address, {required String? Function() silentHost}) async {
    server.answers['GET /System/Info/Public'] = (ApiRequest request) => request.uri.host == silentHost()
        ? Completer<Object?>().future
        : {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true};
    final addresses = services.accounts.addressesOf('s1')!..add(Uri.parse(address));
    unawaited(addresses.find());
    await settle();
  }

  Future<void> settlePictures() async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
  }

  /// At a desk Enter is what select is on a remote. After a finger the first key would only show where the highlight is, so
  /// someone has pressed one for that already.
  Future<void> press(List<LogicalKeyboardKey> keys) async {
    if (services.hands case final Hands hands when hands.hasFinger) {
      hands.useKeys();
    }
    var hasSelected = false;
    for (final wanted in keys) {
      final key = wanted == select && platform.atHand.value.keyboard ? enterKey : wanted;
      final isSelect = key == select || key == enterKey;
      if (isSelect && hasSelected) {
        // Someone looks at what the last one has opened first.
        await tester.pump(doublePressDelay);
      }
      hasSelected |= isSelect;
      await sendKey(tester, key);
      await tester.pump();
    }
    await settle();
  }

  /// Goes to a row in the list that has the remote, and presses it.
  Future<void> choose(String label) async {
    for (final key in [down, up]) {
      for (var i = 0; i < 20 && !isHighlighted(label); i++) {
        await press([key]);
      }
    }
    expect(isHighlighted(label), isTrue, reason: '$label is out of reach');
    await press([select]);
  }

  /// Opens a page of the settings, which are behind the last button in the bar.
  Future<void> openSettings(String page) async {
    if (_bar == null) {
      await press([up, for (var i = 0; i < 12; i++) right, down]);
    } else {
      session.places.add(Place.settings);
      await settle();
    }
    await choose(page);
  }

  PlacesBar? get _bar => tester.widgetList<PlacesBar>(find.byType(PlacesBar)).firstOrNull;

  /// Goes to one of the places of the first page with the keys, whatever form they have there.
  Future<void> openPlace(String name) async {
    services.hands?.useKeys();
    final open = switch (_bar) {
      PlacesBar(:final places) => places.firstWhere((place) => place.label == name).onSelect,
      null =>
        tester
            .widgetList<ButtonRow>(find.byType(ButtonRow))
            .expand((row) => row.actions)
            .firstWhere((action) => action.label == name)
            .onSelect,
    };
    open();
    await settle();
  }

  /// Where that is in units of the canvas, of which a TV has a few more than points.
  Rect placeOf(Finder what) {
    final place = tester.getRect(what);
    final scale = MediaQuery.sizeOf(tester.element(what)).width * tester.view.devicePixelRatio;
    final perPoint = scale / tester.view.physicalSize.width;
    return Rect.fromPoints(place.topLeft * perPoint, place.bottomRight * perPoint);
  }

  bool isHighlighted(String label) =>
      tester.widgetList<Text>(find.text(label)).any((text) => text.style?.color == Palette.onFocus);

  Future<void> hold(LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(key);
    await tester.sendKeyRepeatEvent(key);
    await settle();
    await tester.sendKeyRepeatEvent(key);
    await tester.sendKeyUpEvent(key);
    await settle();
  }

  /// Types on a keyboard, as a remote with keys or a phone does.
  Future<void> type(String text) async {
    for (final character in text.split('')) {
      await sendKey(tester, LogicalKeyboardKey(character.codeUnitAt(0)), character: character);
    }
    await settle();
  }

  /// Types a line and is done: with Enter at a desk, and otherwise with the last key of the last row.
  Future<void> enter(String text) async {
    await type(text);
    await press(platform.hasTextInput ? [enterKey] : [down, down, down, down, right, right, right, right, select]);
  }

  /// Presses keys together, such as Ctrl and A.
  Future<void> chord(LogicalKeyboardKey held, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(held);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(held);
    await settle();
  }

  /// What the open menu offers. On a sheet, first what is at its foot, and then from the top down.
  List<String> get choices {
    final sheet = find.byType(ActionSheet);
    if (sheet.evaluate().isEmpty) {
      return [for (final option in _menu.options) option.label];
    }

    Iterable<T> all<T extends Widget>() => tester.widgetList(find.descendant(of: sheet, matching: find.byType(T)));
    return [
      for (final button in all<BroadButton>()) button.label,
      for (final tile in all<ButtonTile>()) tile.label,
      for (final row in all<OptionRow>()) row.option.label,
    ];
  }

  /// Pages can have a list of their own below it.
  OptionList<Object?> get _menu => tester.widget(find.byWidgetPredicate((widget) => widget is OptionList).last);

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await settle();
  }

  /// Takes the app down, so that nothing it started outlives the test. The last to give up are lists that failed.
  Future<void> finish() async {
    await tester.pumpWidget(const SizedBox());
    running?.close();
    await settle(retryDelay * 2);
  }
}

/// Computers offer every key to the app first. What it has no use for goes to the text field.
Future<void> sendKey(WidgetTester tester, LogicalKeyboardKey key, {String? character}) async {
  final isUsed = await tester.sendKeyEvent(key, character: character);
  final field = DeskText.inUse;
  if (isUsed || field == null) {
    return;
  }

  if (character != null) {
    final value = field.textEditingValue;
    final end = TextSelection.collapsed(offset: value.selection.start + character.length);
    tester.testTextInput.updateEditingValue(value.replaced(value.selection, character).copyWith(selection: end));
  }
  if (key == enterKey) {
    await tester.testTextInput.receiveAction(TextInputAction.done);
  }
}

Future<void> saveScreen(String path) async {
  final boundary = rootBoundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: View.of(rootBoundary.currentContext!).devicePixelRatio);
  final bytes = await image.toByteData(format: ImageByteFormat.png);
  await File(path).writeAsBytes(bytes!.buffer.asUint8List());
}

/// All there is on a phone, on a computer, and on a TV.
const AtHand inHand = (touch: true, pointer: false, keyboard: false);
const AtHand onDesk = (touch: false, pointer: true, keyboard: true);
const AtHand nothingInHand = (touch: false, pointer: false, keyboard: false);

/// What the system has in front of the app, in points, and how much larger the device wants its texts.
void setDevice(WidgetTester tester, {EdgeInsets edges = EdgeInsets.zero, double textScale = 1}) {
  final sides = edges * tester.view.devicePixelRatio;
  tester.view.viewPadding = tester.view.padding = FakeViewPadding(
    left: sides.left,
    top: sides.top,
    right: sides.right,
    bottom: sides.bottom,
  );
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// How many widgets of one kind are built while [act] goes on, also those that were there before.
Future<int> countBuilt<T extends Widget>(Future<void> Function() act, {bool Function(Element element)? where}) async {
  var count = 0;
  debugOnRebuildDirtyWidget = (element, _) => count += element.widget is T && (where == null || where(element)) ? 1 : 0;
  try {
    await act();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return count;
}

/// The time in a test. It begins with the first of January 2015 wherever the test runs, and not only in Greenwich as the
/// clock of Flutter does.
DateTime testNow(WidgetTester tester) => tester.binding.clock.now().add(DateTime(2015).difference(DateTime.utc(2015)));

/// The same steps a device goes through.
void hideApp(WidgetTester tester) => [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
].forEach(tester.binding.handleAppLifecycleStateChanged);

void showApp(WidgetTester tester) => [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
].forEach(tester.binding.handleAppLifecycleStateChanged);

const up = LogicalKeyboardKey.arrowUp;
const down = LogicalKeyboardKey.arrowDown;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const select = LogicalKeyboardKey.select;
const enterKey = LogicalKeyboardKey.enter;

Map<String, Object?> newPage(List<Map<String, Object?>> items, {int? total}) => {
  'Items': items,
  'TotalRecordCount': total ?? items.length,
};

Map<String, Object?> newFilm(int number, {Map<String, Object?> extra = const {}}) => {
  'Id': 'm$number',
  'Name': 'Film $number',
  'Type': 'Movie',
  'ProductionYear': 2000 + number,
  'RunTimeTicks': const Duration(minutes: 90).inTicks,
  'MediaSources': [
    {
      'Id': 'source$number',
      'Protocol': 'File',
      'Container': 'mkv',
      'RunTimeTicks': const Duration(minutes: 90).inTicks,
      'SupportsDirectPlay': true,
      'DefaultAudioStreamIndex': 1,
      'MediaStreams': [
        {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'Width': 1920, 'Height': 1080},
        {'Type': 'Audio', 'Index': 1, 'Codec': 'aac', 'DisplayTitle': 'English'},
        {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'DisplayTitle': 'French'},
      ],
    },
  ],
  ...extra,
};

final defaultAnswers = <String, Object?>{
  'GET /DisplayPreferences/usersettings': {
    'CustomPrefs': {
      'homesection0': 'resume',
      'homesection1': 'nextup',
      'homesection2': 'latestmedia',
      for (var i = 3; i < 10; i++) 'homesection$i': 'none',
    },
  },
  'GET /UserViews': newPage([
    {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
  ]),
  'GET /UserItems/Resume': newPage([
    newFilm(
      1,
      extra: {
        'UserData': {'PlaybackPositionTicks': const Duration(minutes: 30).inTicks},
      },
    ),
  ]),
  'GET /Shows/NextUp': newPage(const []),
  'GET /Items/Latest': [for (var i = 1; i <= 12; i++) newFilm(i)],
  'GET /Items': (ApiRequest request) {
    final start = int.parse(request.uri.queryParameters['startIndex'] ?? '0');
    return newPage([for (var i = start; i < start + 60 && i < 100; i++) newFilm(i)], total: 100);
  },
  for (var i = 0; i < 100; i++) ...{
    'GET /Items/m$i': newFilm(i),
    'GET /Items/m$i/Similar': newPage([newFilm(50)]),
    'POST /Items/m$i/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': newFilm(i)['MediaSources']},
  },
  'POST /Sessions/Capabilities/Full': 204,
  'POST /Sessions/Playing': 204,
  'POST /Sessions/Playing/Progress': 204,
  'POST /Sessions/Playing/Stopped': 204,
  'DELETE /Videos/ActiveEncodings': 204,
};
