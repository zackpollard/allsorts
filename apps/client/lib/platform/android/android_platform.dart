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
import '../shared/playlist_relay.dart';
import 'android_capabilities.dart';
import 'android_controls.dart';
import 'android_device.dart';
import 'android_sound.dart';
import 'claiming_player.dart';

class AndroidPlatform implements ClientPlatform {
  AndroidPlatform._({required this.store, required AndroidFacts facts, required HttpClient http})
    : _facts = facts,
      _http = http;

  /// What only the package for Android holds, by its name, and the file with its licence. That lies beside the code for
  /// Android, so that no other device gets it.
  static const licences = {'AndroidX': 'apache_2', 'Kotlin': 'apache_2'};

  static const _device = AndroidDevice();

  /// [http] fetches the pictures.
  static Future<AndroidPlatform> load(Logger logger, {required HttpClient http}) async {
    final facts = await _device.describe();
    return AndroidPlatform._(store: await FileStore.open(Directory(facts.data)), facts: facts, http: http);
  }

  /// A part of what the device has: 40 MB of 1 GB, 80 MB of 2 GB as on a Samsung TV. The least is enough for a picture
  /// as large as the screen and the cards of a few rows. More than the most would hold what nobody goes back to.
  static int choosePictureMemory(int memory) => (memory ~/ 24).clamp(40 << 20, 128 << 20);

  final AndroidFacts _facts;
  final HttpClient _http;

  @override
  String get deviceName => _facts.name;

  @override
  String get software => 'Android ${_facts.version}, ${_facts.build}';

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock = LinuxClock();

  @override
  final VideoPlayer player = ClaimingPlayer(const MissingPlayer(), AndroidSound());

  @override
  final PlaylistRelay relay = LoopbackRelay();

  /// As on other TVs, music rests while the app is away. Android would only let it go on with a notice that stays.
  @override
  WhileHidden get whileHidden => WhileHidden.nothing;

  @override
  SleepWatch? get sleep => null;

  @override
  bool get isAtDesk => false;

  @override
  bool get followsMouse => false;

  @override
  FullScreen? get fullScreen => null;

  @override
  AppMenus? get menus => null;

  @override
  int get pictureMemory => choosePictureMemory(_facts.memory);

  @override
  PlaybackCapabilities get capabilities => androidCapabilities;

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
  OtherApps? get otherApps => _facts.hasYouTube ? _device : null;

  @override
  final MediaControls mediaControls = AndroidControls();

  @override
  Observable<bool>? get hasSoundOutput => null;

  @override
  Widget buildVideo(BuildContext context) => const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand());

  @override
  Future<void> keepScreenOn({required bool isOn}) => _device.keepScreenOn(isOn: isOn);

  /// It is another page in front of this app, as if somebody had left.
  @override
  bool get screensaverEndsMusic => true;

  @override
  bool get isComingBack => _facts.isComingBack;

  /// Google wants Back to lead out of every app without a question.
  @override
  bool get asksBeforeExit => false;

  /// `MainActivity.kt` says what becomes of the app then.
  @override
  Future<void> exit() => SystemNavigator.pop();
}
