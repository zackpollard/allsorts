import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../platform.dart';
import '../shared/disk_pictures.dart';
import '../shared/file_store.dart';
import '../shared/lan_discovery.dart';
import '../shared/linux_clock.dart';
import '../shared/picture_memory.dart';
import '../shared/playlist_relay.dart';
import '../shared/video_hole.dart';
import 'back_button.dart';
import 'player_library.dart';
import 'player_services.dart';
import 'player_window.dart';
import 'tv_memory.dart';
import 'tv_place.dart';
import 'tv_services.dart';
import 'webos_apps.dart';
import 'webos_capabilities.dart';
import 'webos_facts.dart';
import 'webos_player.dart';
import 'webos_report.dart';
import 'webos_screen.dart';

/// LG TVs with webOS 26 or later.
class WebosPlatform implements ClientPlatform {
  WebosPlatform._({
    required WebosFacts facts,
    required this.store,
    required this.clock,
    required WebosScreen screen,
    required this.otherApps,
    required this.player,
    required int memory,
    required String directory,
    required HttpClient http,
  }) : capabilities = webosCapabilities(facts),
       deviceName = 'LG TV ${facts.model ?? ''}'.trim(),
       software = [facts.system, facts.firmware, Platform.operatingSystemVersion].nonNulls.join(' '),
       _screen = screen,
       _memory = memory,
       _directory = directory,
       _http = http;

  /// What only the TV's package holds, by its name, and the file with its licence.
  static const licences = {'JSON for Modern C++': 'nlohmann_json', 'flutter-webos': 'flutter_webos'};

  /// [http] fetches the pictures. The program around the app says in [environment] where the app may write.
  static Future<WebosPlatform> load(Logger logger, {required HttpClient http, Map<String, String>? environment}) async {
    final surroundings = environment ?? Platform.environment;
    final directory = surroundings['FLUTTER_APPDATA_HOME'];
    if (directory == null) {
      throw StateError('The TV did not name a data directory');
    }

    hearBackButton();
    final services = TvServices(logger);
    final (facts, timeZone, store) = await (
      WebosFacts.ask(services),
      findTimeZone(services),
      FileStore.open(Directory(directory)),
    ).wait;
    final appId = surroundings['FLUTTER_APP_ID'] ?? 'org.everyfin';
    final forPlayer = PlayerServices(services, logger: logger, appId: appId);
    final platform = WebosPlatform._(
      facts: facts,
      store: store,
      clock: LinuxClock(rule: timeZone),
      screen: WebosScreen(services, appId: appId, logger: logger),
      otherApps: WebosApps(services),
      player: WebosPlayer(
        films: FilmLibrary(NativeFilms(), logger: logger),
        window: FilmWindow(logger: logger),
        appId: appId,
        askShownRange: forPlayer.askShownRange,
        changeVolume: forPlayer.changeVolume,
      ),
      memory: readMemory(),
      directory: directory,
      http: http,
    );
    if (devBridgeUrl.isNotEmpty) {
      unawaited(reportTv(services, logger));
    }
    return platform;
  }

  final WebosScreen _screen;
  final int _memory;
  final String _directory;
  final HttpClient _http;

  @override
  final String deviceName;

  @override
  final String software;

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock;

  @override
  final WebosPlayer player;

  @override
  final PlaylistRelay relay = LoopbackRelay();

  @override
  DeviceUse get use => DeviceUse.shared;

  @override
  WhileHidden get whileHidden => WhileHidden.nothing;

  /// Off, the TV may leave the app in front. On again, it may have another one there.
  @override
  Observable<bool> get hasWindow => _screen.hasApp;

  @override
  SleepWatch? get sleep => null;

  @override
  bool get isNear => false;

  @override
  bool get isPointedAt => true;

  @override
  bool get hasTextInput => false;

  @override
  bool get hasKeysOfComposing => false;

  @override
  bool get hasVolume => false;

  @override
  bool get needsScreensaver => true;

  @override
  final Observable<AtHand> atHand = Observable(const (touch: false, pointer: false, keyboard: false));

  @override
  final Observable<Rect?> windowButtons = Observable(null);

  @override
  FullScreen? get fullScreen => null;

  @override
  ScreenCare? get screenCare => null;

  @override
  SmallWindow? get smallWindow => null;

  @override
  AppMenus? get menus => null;

  @override
  IconChoice? get iconChoice => null;

  /// The most is what the other TVs have. The smallest ones have so little that LG ends apps for others.
  @override
  int get pictureMemory => choosePictureMemory(_memory, least: 40 << 20, most: 80 << 20);

  @override
  final PlaybackCapabilities capabilities;

  @override
  PictureStore openPictures(
    DateTime Function() now, {
    required KnownAddresses? Function(String serverId) addressesOf,
  }) => DiskPictures(Directory('$_directory/pictures'), http: _http, now: now, addressesOf: addressesOf);

  @override
  ServerDiscovery get discovery => const LanDiscovery();

  @override
  CastSearch? get castSearch => null;

  @override
  CodeReader? get codeReader => null;

  @override
  PictureChooser? get pictureChooser => null;

  @override
  AppLinks? get links => null;

  @override
  Network? get network => null;

  @override
  final OtherApps otherApps;

  @override
  MediaControls? get mediaControls => null;

  @override
  Observable<bool>? get hasSoundOutput => null;

  @override
  Widget buildVideo(BuildContext context) => VideoHole(picture: player.pictureSize, shape: player.shape);

  @override
  Future<void> keepScreenOn({required bool isOn}) async => _screen.keepOn(isOn: isOn);

  @override
  SystemPlayer? get systemPlayer => null;

  @override
  MediaTreeHost? get mediaTree => null;

  @override
  TitleKeeping? get titles => null;

  @override
  Car? get car => null;

  @override
  bool get screensaverHidesApp => false;

  @override
  bool? get isComingBack => null;

  @override
  BackAtStart get backAtStart => BackAtStart.asks;

  @override
  Future<void> exit() => SystemNavigator.pop();

  /// Only a computer puts this app on a TV.
  @override
  Future<VersionWay?> findVersionWay() async => const VersionTold();
}
