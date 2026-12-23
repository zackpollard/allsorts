import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform.dart';
import '../shared/disk_pictures.dart';
import '../shared/file_store.dart';
import '../shared/lan_discovery.dart';
import '../shared/linux_clock.dart';
import '../shared/missing_player.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_capabilities.dart';
import '../shared/mpv/mpv_player.dart';
import '../shared/playlist_relay.dart';
import 'closed_files.dart';
import 'folder_lock.dart';
import 'linux_device.dart';
import 'linux_full_screen.dart';
import 'mpv_library.dart';
import 'video_texture.dart';

class LinuxPlatform implements ClientPlatform {
  LinuxPlatform._({
    required this.store,
    required LinuxDevice device,
    required Directory cache,
    required HttpClient http,
    required Mpv? mpv,
    required VideoTexture texture,
    required Logger logger,
  }) : _device = device,
       _cache = cache,
       _http = http,
       _texture = texture,
       capabilities = mpvCapabilities(mpv?.abilities ?? _withoutMpv),
       _player = mpv == null ? null : MpvPlayer(mpv, screen: texture, logger: logger);

  /// [http] fetches the pictures.
  static Future<LinuxPlatform> load(
    Logger logger, {
    required HttpClient http,
    Future<Mpv?> Function(Logger logger) openMpv = openMpv,
  }) async {
    void protect(FileSystemEntity entity) {
      if (!closeToOthers(entity)) {
        logger.error('Other people on this computer may be able to read what is kept here');
      }
    }

    final opening = openMpv(logger);
    final device = LinuxDevice(logger);
    final folders = await device.findFolders();
    final data = Directory(folders.data);
    final store = await FileStore.open(data, protect: protect);
    await lockFolder(data);
    // The pictures tell what someone looks at.
    final cache = await Directory(folders.cache).create(recursive: true);
    protect(cache);
    return LinuxPlatform._(
      store: store,
      device: device,
      cache: cache,
      http: http,
      mpv: await opening,
      texture: VideoTexture(),
      logger: logger,
    );
  }

  /// The name of the computer without the network it is in, as most routers add one.
  static String nameDevice(String host) => switch (host.split('.').first) {
    '' || 'localhost' => 'Linux',
    final name => name,
  };

  /// For asking the server. What it answers then does not play, and the app says why.
  static const _withoutMpv = (codecs: {'h264', 'aac'}, files: {'mov', 'mpegts'});

  final LinuxDevice _device;
  final Directory _cache;
  final HttpClient _http;
  final VideoTexture _texture;
  final MpvPlayer? _player;

  @override
  String get deviceName => nameDevice(Platform.localHostname);

  @override
  String get software => Platform.operatingSystemVersion;

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock = LinuxClock();

  @override
  VideoPlayer get player => _player ?? const MissingPlayer();

  @override
  final PlaylistRelay relay = LoopbackRelay();

  @override
  bool get isAtDesk => true;

  @override
  bool get followsMouse => true;

  @override
  final FullScreen fullScreen = LinuxFullScreen();

  @override
  WhileHidden get whileHidden => WhileHidden.everything;

  /// Large screens have large pictures, and a computer has memory for more of them than a TV.
  @override
  int get pictureMemory => 256 << 20;

  @override
  final PlaybackCapabilities capabilities;

  @override
  PictureStore openPictures(
    DateTime Function() now, {
    required KnownAddresses? Function(String serverId) addressesOf,
  }) => DiskPictures(Directory('${_cache.path}/pictures'), http: _http, now: now, addressesOf: addressesOf);

  @override
  ServerDiscovery get discovery => const LanDiscovery();

  @override
  OtherApps get otherApps => _device;

  /// The media keys of a desktop, and what it shows of the music, are not connected yet.
  @override
  MediaControls? get mediaControls => null;

  @override
  Widget buildVideo(BuildContext context) => switch (_player) {
    MpvPlayer(:final pictureSize, :final shape) => VideoPicture(
      texture: _texture.id,
      picture: pictureSize,
      shape: shape,
    ),
    null => const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand()),
  };

  @override
  Future<void> keepScreenOn({required bool isOn}) => _device.keepScreenOn(isOn: isOn);

  @override
  bool get asksBeforeExit => false;

  @override
  Future<void> exit() => ServicesBinding.instance.exitApplication(AppExitType.required);
}
