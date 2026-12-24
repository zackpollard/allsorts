import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../constants.dart';
import '../shared/computer.dart';
import '../shared/computer_platform.dart';
import '../shared/host_controls.dart';
import '../shared/input_methods.dart';
import '../shared/lan_discovery.dart';
import '../shared/missing_player.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_capabilities.dart';
import '../shared/mpv/mpv_player.dart';
import '../shared/mpv/player_licences.dart';
import 'account_seal.dart';
import 'closed_files.dart';
import 'mpv_library.dart';
import 'video_layer.dart';
import 'windows_clock.dart';

class WindowsPlatform extends ComputerPlatform {
  WindowsPlatform._({
    required super.computer,
    required super.files,
    required super.http,
    required Mpv? mpv,
    required VideoLayer layer,
    required Logger logger,
  }) : _layer = layer,
       _abilities = mpv?.abilities ?? ComputerPlatform.withoutPlayer,
       _player = mpv == null ? null : MpvPlayer(mpv, screen: layer, logger: logger);

  /// [http] fetches the pictures.
  static Future<WindowsPlatform> load(
    Logger logger, {
    required HttpClient http,
    Future<Mpv?> Function(Logger logger) openMpv = openMpv,
  }) async {
    final opening = openMpv(logger);
    final program = File(Platform.resolvedExecutable).parent.path;
    LicenseRegistry.addLicense(() => readPlayerLicences(Directory('$program\\licences')));
    final computer = Computer(logger, close: closeToOthers, writing: utf8.fuse(AccountSeal(logger)));
    InputMethods().follow();
    final files = await computer.openFolders();
    final layer = VideoLayer(shaders: Directory('${files.cache.path}\\shaders'));
    await layer.findHdr();
    return WindowsPlatform._(
      computer: computer,
      files: files,
      http: http,
      mpv: await opening,
      layer: layer,
      logger: logger,
    );
  }

  final VideoLayer _layer;
  final MpvAbilities _abilities;
  final MpvPlayer? _player;

  @override
  String get deviceName => ComputerPlatform.nameDevice(Platform.localHostname, system: 'Windows');

  @override
  final DeviceClock clock = WindowsClock();

  @override
  final MediaControls mediaControls = HostControls();

  @override
  VideoPlayer get player => _player ?? const MissingPlayer();

  @override
  ServerDiscovery get discovery => devBridgeUrl.isEmpty ? super.discovery : const NoDiscovery();

  late final _ordinary = mpvCapabilities(_abilities);
  late final _inHdr = mpvCapabilities(_abilities, hdr: const [VideoRangeType.hdr10, VideoRangeType.hlg]);

  /// Windows has a switch for HDR, and the window may go to another display.
  @override
  PlaybackCapabilities get capabilities => _layer.isInHdr ? _inHdr : _ordinary;

  @override
  Widget buildVideo(BuildContext context) => switch (_player) {
    MpvPlayer(:final pictureSize, :final shape) => LayeredVideo(layer: _layer, picture: pictureSize, shape: shape),
    null => const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand()),
  };
}
