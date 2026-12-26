import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform.dart';
import '../shared/disk_pictures.dart';
import '../shared/file_store.dart';
import '../shared/lan_discovery.dart';
import '../shared/linux_clock.dart';
import '../shared/missing_player.dart';
import 'back_button.dart';

/// What every TV plays. It only stands here until there is a player that says more.
const _capabilities = PlaybackCapabilities(
  containers: ['mp4'],
  video: [VideoSupport(codec: 'h264', maxWidth: 1920, maxHeight: 1080, maxLevel: 41)],
  audioCodecs: ['aac'],
  segmentFormat: SegmentFormat.ts,
  segmentVideoCodecs: ['h264'],
  segmentAudioCodecs: ['aac'],
);

/// LG TVs with webOS 26 or later.
class WebosPlatform implements ClientPlatform {
  WebosPlatform._({required this.store, required String directory, required HttpClient http})
    : _directory = directory,
      _http = http;

  /// What only the TV's package holds, by its name, and the file with its licence.
  static const licences = {'JSON for Modern C++': 'nlohmann_json', 'flutter-webos': 'flutter_webos'};

  /// [http] fetches the pictures. The program around the app says in [environment] where the app may write.
  static Future<WebosPlatform> load(Logger logger, {required HttpClient http, Map<String, String>? environment}) async {
    final directory = (environment ?? Platform.environment)['FLUTTER_APPDATA_HOME'];
    if (directory == null) {
      throw StateError('The TV did not name a data directory');
    }

    hearBackButton();
    return WebosPlatform._(store: await FileStore.open(Directory(directory)), directory: directory, http: http);
  }

  final String _directory;
  final HttpClient _http;

  @override
  String get deviceName => 'LG TV';

  @override
  String get software => Platform.operatingSystemVersion;

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock = LinuxClock();

  @override
  VideoPlayer get player => const MissingPlayer();

  @override
  PlaylistRelay? get relay => null;

  @override
  DeviceUse get use => DeviceUse.shared;

  @override
  WhileHidden get whileHidden => WhileHidden.nothing;

  @override
  Observable<bool>? get hasWindow => null;

  @override
  SleepWatch? get sleep => null;

  @override
  bool get isNear => false;

  @override
  bool get hasTextInput => false;

  @override
  bool get hasVolume => false;

  @override
  bool get needsScreensaver => true;

  /// LG's remote points, and the app gets clicks and the wheel from that.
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

  /// Posters take little, and a TV has little to spare.
  @override
  int get pictureMemory => 80 << 20;

  @override
  PlaybackCapabilities get capabilities => _capabilities;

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
  OtherApps? get otherApps => null;

  @override
  MediaControls? get mediaControls => null;

  @override
  Observable<bool>? get hasSoundOutput => null;

  @override
  Widget buildVideo(BuildContext context) => const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand());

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

  @override
  BackAtStart get backAtStart => BackAtStart.asks;

  @override
  Future<void> exit() => SystemNavigator.pop();

  /// Only a computer puts this app on a TV.
  @override
  Future<VersionWay?> findVersionWay() async => const VersionTold();
}
