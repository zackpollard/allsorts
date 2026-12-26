import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../platform.dart';
import '../shared/apple_capabilities.dart';
import '../shared/apple_clock.dart';
import '../shared/apple_player.dart';
import '../shared/claiming_player.dart';
import '../shared/device_sound.dart';
import '../shared/disk_pictures.dart';
import '../shared/file_store.dart';
import '../shared/host_code_reader.dart';
import '../shared/host_controls.dart';
import '../shared/host_network.dart';
import '../shared/host_picture_chooser.dart';
import '../shared/host_screen_care.dart';
import '../shared/host_small_window.dart';
import '../shared/neighbour_search.dart';
import '../shared/picture_memory.dart';
import '../shared/playlist_relay.dart';
import '../shared/surroundings.dart';
import '../shared/system_icon.dart';
import '../shared/system_cast_search.dart';
import '../shared/video_hole.dart';
import 'ios_device.dart';
import 'ios_titles.dart';

class IosPlatform implements ClientPlatform {
  IosPlatform._({
    required this.store,
    required IosDevice device,
    required IosFacts facts,
    required AppleAbilities abilities,
    required ApplePlayer videos,
    required Surroundings surroundings,
    required this.network,
    required this.screenCare,
    required HttpClient http,
  }) : _device = device,
       _facts = facts,
       _abilities = abilities,
       _videos = videos,
       _surroundings = surroundings,
       _http = http;

  /// [http] fetches the pictures.
  static Future<IosPlatform> load(Logger logger, {required HttpClient http}) async {
    final device = IosDevice(logger);
    final (facts, abilities, surroundings, network, screenCare) = await (
      device.describe(),
      AppleAbilities.ask(logger),
      Surroundings.look(),
      HostNetwork.look(),
      HostScreenCare.look(),
    ).wait;
    return IosPlatform._(
      store: await FileStore.open(Directory(facts.data)),
      device: device,
      facts: facts,
      abilities: abilities,
      videos: ApplePlayer(logger),
      surroundings: surroundings,
      network: network,
      screenCare: screenCare,
      http: http,
    );
  }

  final IosDevice _device;
  final IosFacts _facts;
  final AppleAbilities _abilities;
  final ApplePlayer _videos;
  final Surroundings _surroundings;
  final HttpClient _http;

  @override
  String get deviceName => _facts.kind;

  @override
  String get software => _facts.system;

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock = AppleClock();

  /// iOS has other apps go on the moment they may.
  @override
  late final VideoPlayer player = ClaimingPlayer(_videos, DeviceSound(), waitsForRest: true);

  @override
  final PlaylistRelay relay = LoopbackRelay();

  @override
  DeviceUse get use => DeviceUse.carried;

  /// iOS stops every app that is out of sight, unless there is something to hear.
  @override
  WhileHidden get whileHidden => WhileHidden.music;

  @override
  Observable<bool>? get hasWindow => null;

  @override
  SleepWatch? get sleep => null;

  /// In a hand is closer still. The words are typed with the keyboard of the system, and Back is on the screen.
  @override
  bool get isNear => true;

  @override
  bool get isPointedAt => false;

  @override
  bool get hasTextInput => true;

  @override
  bool get hasKeysOfComposing => true;

  @override
  bool get hasVolume => false;

  @override
  bool get needsScreensaver => false;

  @override
  Observable<AtHand> get atHand => _surroundings.atHand;

  @override
  Observable<Rect?> get windowButtons => _surroundings.windowButtons;

  @override
  FullScreen? get fullScreen => null;

  /// Only its owner changes how loud it is.
  @override
  final ScreenCare screenCare;

  /// iOS shows no more than the picture there.
  @override
  late final SmallWindow? smallWindow = _facts.hasSmallWindow ? HostSmallWindow(takesApp: false) : null;

  @override
  AppMenus? get menus => null;

  @override
  late final IconChoice iconChoice = SystemIcon(_device.logger, find: _device.findIcon, show: _device.showIcon);

  /// As much as a computer from 6 GB on. iOS ends apps that take too much, and has these given up before it does.
  @override
  int get pictureMemory => choosePictureMemory(_facts.memory, least: 64 << 20, most: 256 << 20);

  @override
  PlaybackCapabilities get capabilities => _abilities.capabilities;

  @override
  PictureStore openPictures(
    DateTime Function() now, {
    required KnownAddresses? Function(String serverId) addressesOf,
  }) => DiskPictures(Directory('${_facts.cache}/pictures'), http: _http, now: now, addressesOf: addressesOf);

  /// Only Apple's word for each app lets it ask everyone at home at once. A development build asks nobody but the device
  /// it runs on, and a simulated one the Mac around it.
  @override
  ServerDiscovery get discovery => NeighbourSearch(
    findOwn: devBridgeUrl.isEmpty ? NeighbourSearch.findOwnAddresses : () async => [InternetAddress.loopbackIPv4],
    isRefused: _device.isKeptFrom,
    openSettings: _device.openSettings,
  );

  @override
  late final CodeReader? codeReader = _facts.hasCamera ? HostCodeReader() : null;

  @override
  final PictureChooser pictureChooser = const HostPictureChooser(hidesApp: false);

  /// Apple lets an address open an app only with a paid membership.
  @override
  AppLinks? get links => null;

  /// A simulated device asks the Mac around it.
  @override
  late final CastSearch castSearch = SystemCastSearch(
    isHereOnly: devBridgeUrl.isNotEmpty,
    openSettings: _device.openSettings,
  );

  @override
  final Network network;

  @override
  OtherApps get otherApps => _device;

  @override
  final MediaControls mediaControls = HostControls();

  @override
  Observable<bool>? get hasSoundOutput => null;

  @override
  Widget buildVideo(BuildContext context) =>
      VideoHole(picture: _videos.pictureSize, shape: _videos.shape, onFrame: _videos.moveTo);

  @override
  Future<void> keepScreenOn({required bool isOn}) => _device.keepScreenOn(isOn: isOn);

  @override
  SystemPlayer? get systemPlayer => null;

  @override
  MediaTreeHost? get mediaTree => null;

  @override
  late final TitleKeeping titles = IosTitles(
    _device.logger,
    isLineCostly: () => network.way.value.kind == NetworkKind.costly,
  );

  @override
  Car? get car => null;

  @override
  bool get screensaverHidesApp => false;

  @override
  bool get isComingBack => _facts.isComingBack;

  @override
  BackAtStart get backAtStart => BackAtStart.nothing;

  /// No app for iOS closes itself. People leave it.
  @override
  Future<void> exit() async {}

  /// Only a computer or a shop puts apps on it.
  @override
  Future<VersionWay?> findVersionWay() async => const VersionTold();
}
