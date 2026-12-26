import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_videohole/video_player_platform_interface.dart' show PlayerLine, VideoPlayerTizen;

import '../../constants.dart';
import '../platform.dart';
import '../shared/disk_pictures.dart';
import '../shared/file_store.dart';
import '../shared/lan_discovery.dart';
import '../shared/linux_clock.dart';
import '../shared/playlist_relay.dart';
import '../shared/video_hole.dart';
import 'player_watch.dart';
import 'tizen_capabilities.dart';
import 'tizen_player.dart';
import 'tv_apps.dart';
import 'tv_facts.dart';

class TizenPlatform implements ClientPlatform {
  TizenPlatform._({
    required this.deviceName,
    required this.software,
    required this.store,
    required this.relay,
    required this.capabilities,
    required this.otherApps,
    required String directory,
    required HttpClient http,
  }) : _directory = directory,
       _http = http;

  /// What only the TV's package holds, by its name, and the file with its licence.
  static const licences = {
    // Inside the video plugin.
    'JSON for Modern C++': 'nlohmann_json',
    'flutter-tizen': 'flutter_tizen',
  };
  static const _device = TvDevice();

  /// [http] fetches the pictures.
  static Future<TizenPlatform> load(Logger logger, {required HttpClient http}) async {
    final relay = LoopbackRelay();
    final watch = PlayerWatch(
      log: logger.debug,
      relay: relay,
      countEvents: () => VideoPlayerTizen.eventCount,
      isThorough: devBridgeUrl.isNotEmpty,
    );
    PlayerLine.onCall = (name, time) => unawaited(watch.follow(name, time));
    final facts = await _device.describe();
    final directory = facts['dataDirectory'] as String?;
    if (directory == null) {
      throw StateError('The TV did not name a data directory: $facts');
    }

    final store = await FileStore.open(Directory(directory));
    final software = facts['software'] as String? ?? '';
    final model = facts['model'] as String? ?? '';
    TvDecoders? decoders;
    try {
      decoders = await _device.askDecoders(
        video: videoQuestions,
        sound: soundQuestions,
        store: store,
        software: software,
      );
    } on Exception catch (error, stack) {
      logger.error('The TV was not asked what it decodes', error, stack);
    }
    return TizenPlatform._(
      deviceName: 'Samsung TV $model'.trim(),
      software: software,
      store: store,
      relay: relay,
      capabilities: tizenCapabilities(TvFacts.of(facts, decoders: decoders)),
      otherApps: TvApps(logger),
      directory: directory,
      http: http,
    );
  }

  final String _directory;
  final HttpClient _http;

  @override
  final String deviceName;

  @override
  final String software;

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock = LinuxClock();

  @override
  final TizenVideoPlayer player = TizenVideoPlayer();

  @override
  final PlaylistRelay relay;

  @override
  DeviceUse get use => DeviceUse.shared;

  /// The TV takes the player away from hidden apps.
  @override
  WhileHidden get whileHidden => WhileHidden.nothing;

  @override
  Observable<bool>? get hasWindow => null;

  @override
  SleepWatch? get sleep => null;

  @override
  bool get isNear => false;

  @override
  bool get isPointedAt => false;

  @override
  bool get hasTextInput => false;

  @override
  bool get hasKeysOfComposing => false;

  @override
  bool get hasVolume => false;

  @override
  bool get needsScreensaver => true;

  /// From a mouse, or a remote that points, a TV gets clicks and the wheel. It always worked like that here.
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

  /// A TV shows what the package came with, and the app shows its icon nowhere itself.
  @override
  IconChoice? get iconChoice => null;

  /// Posters take little, and a TV has little to spare.
  @override
  int get pictureMemory => 80 << 20;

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

  /// The TV's player sees to that.
  @override
  Future<void> keepScreenOn({required bool isOn}) async {}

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

  /// Samsung wants TV apps to, and Back is easily pressed once too often.
  @override
  BackAtStart get backAtStart => BackAtStart.asks;

  @override
  Future<void> exit() => SystemNavigator.pop();

  /// Only a computer puts this app on a TV.
  @override
  Future<VersionWay?> findVersionWay() async => const VersionTold();
}
