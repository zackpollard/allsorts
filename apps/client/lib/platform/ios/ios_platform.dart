import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../platform.dart';
import '../shared/apple_clock.dart';
import '../shared/claiming_player.dart';
import '../shared/computer_platform.dart';
import '../shared/device_sound.dart';
import '../shared/disk_pictures.dart';
import '../shared/file_store.dart';
import '../shared/host_controls.dart';
import '../shared/missing_player.dart';
import '../shared/mpv/mpv_capabilities.dart';
import '../shared/neighbour_search.dart';
import '../shared/playlist_relay.dart';
import 'ios_device.dart';
import 'surroundings.dart';

class IosPlatform implements ClientPlatform {
  IosPlatform._({
    required this.store,
    required IosDevice device,
    required IosFacts facts,
    required Surroundings surroundings,
    required HttpClient http,
  }) : _device = device,
       _facts = facts,
       _surroundings = surroundings,
       _http = http;

  /// [http] fetches the pictures.
  static Future<IosPlatform> load(Logger logger, {required HttpClient http}) async {
    final device = IosDevice(logger);
    final (facts, surroundings) = await (device.describe(), Surroundings.look()).wait;
    final store = await FileStore.open(Directory(facts.data));
    return IosPlatform._(store: store, device: device, facts: facts, surroundings: surroundings, http: http);
  }

  /// A part of what the device has: 85 MB of the 2 GB of the oldest ones, and as much as a computer from 6 GB on. iOS ends
  /// apps that take too much, and has these given up before it does.
  static int choosePictureMemory(int memory) => (memory ~/ 24).clamp(64 << 20, 256 << 20);

  final IosDevice _device;
  final IosFacts _facts;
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
  final VideoPlayer player = ClaimingPlayer(const MissingPlayer(), DeviceSound(), waitsForRest: true);

  @override
  final PlaylistRelay relay = LoopbackRelay();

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
  bool get isAtDesk => true;

  @override
  bool get followsMouse => true;

  @override
  Observable<AtHand> get atHand => _surroundings.atHand;

  @override
  Observable<Rect?> get windowButtons => _surroundings.windowButtons;

  @override
  FullScreen? get fullScreen => null;

  @override
  AppMenus? get menus => null;

  @override
  int get pictureMemory => choosePictureMemory(_facts.memory);

  @override
  PlaybackCapabilities get capabilities => mpvCapabilities(ComputerPlatform.withoutPlayer);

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
  OtherApps get otherApps => _device;

  @override
  final MediaControls mediaControls = HostControls();

  @override
  Observable<bool>? get hasSoundOutput => null;

  @override
  Widget buildVideo(BuildContext context) => const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand());

  @override
  Future<void> keepScreenOn({required bool isOn}) => _device.keepScreenOn(isOn: isOn);

  @override
  bool get screensaverHidesApp => false;

  @override
  bool get isComingBack => _facts.isComingBack;

  @override
  bool get asksBeforeExit => false;

  /// No app for iOS closes itself. People leave it.
  @override
  Future<void> exit() async {}
}
