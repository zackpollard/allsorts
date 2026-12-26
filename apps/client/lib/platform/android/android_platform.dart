import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../i18n.dart';
import '../platform.dart';
import '../shared/claiming_player.dart';
import '../shared/device_sound.dart';
import '../shared/disk_pictures.dart';
import '../shared/file_store.dart';
import '../shared/host_code_reader.dart';
import '../shared/host_links.dart';
import '../shared/host_picture_chooser.dart';
import '../shared/lan_discovery.dart';
import '../shared/linux_clock.dart';
import '../shared/playlist_relay.dart';
import '../shared/system_icon.dart';
import '../shared/video_hole.dart';
import 'android_capabilities.dart';
import 'android_car.dart';
import 'android_controls.dart';
import 'android_device.dart';
import 'android_hand.dart';
import 'android_installer.dart';
import 'android_player.dart';
import 'android_small_window.dart';
import 'android_titles.dart';

class AndroidPlatform implements ClientPlatform {
  AndroidPlatform._(
    this._logger, {
    required this.store,
    required AndroidFacts facts,
    required AndroidAbilities abilities,
    required AndroidHand? hand,
    required AndroidCar? car,
    required HttpClient http,
  }) : _facts = facts,
       _abilities = abilities,
       _hand = hand,
       _car = car,
       _http = http,
       _videos = AndroidPlayer(_logger);

  /// What only the package for Android holds, by its name, and the file with its licence. That lies beside the code for
  /// Android, so that no other device gets it.
  static const licences = {'AndroidX': 'apache_2', 'Guava': 'apache_2', 'Kotlin': 'apache_2', 'ZXing': 'apache_2'};

  static const _device = AndroidDevice();

  /// [http] fetches the pictures.
  static Future<AndroidPlatform> load(Logger logger, {required HttpClient http, required DeviceKind kind}) async {
    final asked = AndroidAbilities.ask(logger);
    final hand = kind == DeviceKind.tv ? null : AndroidHand.look();
    final facts = await _device.describe();
    final store = await FileStore.open(Directory(facts.data));
    return AndroidPlatform._(
      logger,
      store: store,
      facts: facts,
      abilities: await asked,
      hand: await hand,
      car: switch (facts.car) {
        final CarState state => AndroidCar(Observable(state)),
        null => null,
      },
      http: http,
    );
  }

  /// A part of what the device has: 40 MB of 1 GB, 80 MB of 2 GB as on a Samsung TV. The least is enough for a picture
  /// as large as the screen and the cards of a few rows. More than the most would hold what nobody goes back to. The
  /// graphics chip needs a third more than this, because Flutter keeps smaller copies of each picture to draw it small.
  static int choosePictureMemory(int memory) => (memory ~/ 24).clamp(40 << 20, 128 << 20);

  final Logger _logger;
  final AndroidFacts _facts;
  final AndroidAbilities _abilities;

  /// Null on a TV.
  final AndroidHand? _hand;

  /// Null on a TV.
  final AndroidCar? _car;
  final HttpClient _http;
  final AndroidPlayer _videos;

  @override
  String get deviceName => _facts.name;

  @override
  String get software => 'Android ${_facts.version}, ${_facts.build}';

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock = LinuxClock();

  @override
  late final VideoPlayer player = ClaimingPlayer(_videos, DeviceSound());

  @override
  final PlaylistRelay relay = LoopbackRelay();

  @override
  DeviceUse get use => _hand == null ? DeviceUse.shared : DeviceUse.carried;

  /// As on other TVs, music rests there while the app is away.
  @override
  WhileHidden get whileHidden => _hand == null ? WhileHidden.nothing : WhileHidden.music;

  @override
  Observable<bool>? get hasWindow => _hand?.surroundings.hasPage;

  @override
  SleepWatch? get sleep => null;

  @override
  bool get isNear => _hand != null;

  @override
  bool get hasTextInput => _hand != null;

  @override
  bool get hasVolume => false;

  /// What people hold goes dark by itself.
  @override
  bool get needsScreensaver => _hand == null;

  @override
  late final Observable<AtHand> atHand =
      _hand?.surroundings.atHand ?? Observable(const (touch: false, pointer: false, keyboard: false));

  @override
  late final Observable<Rect?> windowButtons = _hand?.surroundings.windowButtons ?? Observable(null);

  @override
  FullScreen? get fullScreen => null;

  @override
  ScreenCare? get screenCare => _hand?.screenCare;

  @override
  late final SmallWindow? smallWindow = _hand != null && _facts.hasSmallWindow ? AndroidSmallWindow() : null;

  @override
  late final CodeReader? codeReader = _hand != null && _facts.hasCamera ? HostCodeReader() : null;

  /// Not on the screen of a car either, see [otherApps].
  @override
  PictureChooser? get pictureChooser => isNear && !_isInCar ? const HostPictureChooser(hidesApp: true) : null;

  @override
  late final AppLinks? links = _hand == null ? null : HostLinks();

  @override
  Car? get car => _car;

  @override
  AppMenus? get menus => null;

  @override
  late final IconChoice iconChoice = SystemIcon(_logger, find: _device.findIcon, show: _device.showIcon);

  @override
  int get pictureMemory => choosePictureMemory(_facts.memory);

  @override
  PlaybackCapabilities get capabilities => _abilities.capabilities;

  @override
  PictureStore openPictures(
    DateTime Function() now, {
    required KnownAddresses? Function(String serverId) addressesOf,
  }) => DiskPictures(Directory('${_facts.cache}/pictures'), http: _http, now: now, addressesOf: addressesOf);

  /// Android holds back what is sent to everyone at once, unless an app has a lock for it. Servers answer only whoever
  /// asked, so this needs neither the lock nor the permission that goes with it.
  @override
  ServerDiscovery get discovery => const LanDiscovery();

  @override
  CastSearch? get castSearch => _hand?.castSearch;

  @override
  Network? get network => _hand?.network;

  bool get _isInCar => _car?.state.value.isInCar ?? false;

  /// None on the screen of a car, where it would open as well: the app could not take its picture away once the car drives.
  @override
  OtherApps? get otherApps {
    if (_isInCar) {
      return null;
    }

    if (isNear) {
      return PagesElsewhere(_device);
    }

    return _facts.hasYouTube ? TvYouTube(_device) : null;
  }

  @override
  late final MediaControls mediaControls = AndroidControls(showsQueue: _hand != null);

  @override
  SystemPlayer? get systemPlayer => _hand?.systemPlayer;

  @override
  MediaTreeHost? get mediaTree => _hand?.mediaTree;

  @override
  late final TitleKeeping? titles = switch (_hand?.network) {
    final Network network => AndroidTitles(_logger, isLineCostly: () => network.way.value.kind == NetworkKind.costly),
    null => null,
  };

  @override
  Observable<bool>? get hasSoundOutput => null;

  @override
  Widget buildVideo(BuildContext context) =>
      VideoHole(picture: _videos.pictureSize, shape: _videos.shape, onFrame: _videos.moveTo);

  @override
  Future<void> keepScreenOn({required bool isOn}) => _device.keepScreenOn(isOn: isOn);

  /// On a TV it is another page in front of this app, as if somebody had left.
  @override
  bool get screensaverHidesApp => _hand == null;

  @override
  bool get isComingBack => _facts.isComingBack;

  /// Google wants Back to lead out of every app without a question.
  @override
  BackAtStart get backAtStart => _hand == null ? BackAtStart.closes : BackAtStart.hides;

  /// `MainActivity.kt` says what becomes of the app then.
  @override
  Future<void> exit() => SystemNavigator.pop();

  @override
  Future<VersionWay?> findVersionWay() => AndroidInstaller.findWay();
}
