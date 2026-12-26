import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../../theme.dart';
import '../platform.dart';
import '../shared/computer.dart';
import '../shared/computer_platform.dart';
import '../shared/linux_clock.dart';
import '../shared/missing_player.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_capabilities.dart';
import '../shared/mpv/mpv_player.dart';
import '../shared/mpv/player_licences.dart';
import '../shared/window_icon.dart';
import 'linux_discovery.dart';
import 'mpv_library.dart';
import 'sound_outputs.dart';
import 'video_texture.dart';

class LinuxPlatform extends ComputerPlatform {
  LinuxPlatform._({
    required super.computer,
    required super.files,
    required super.http,
    required super.iconChoice,
    required Mpv? mpv,
    required VideoTexture texture,
    required Logger logger,
  }) : _texture = texture,
       capabilities = mpvCapabilities(mpv?.abilities ?? ComputerPlatform.withoutPlayer),
       _player = mpv == null
           ? null
           : MpvPlayer(mpv, screen: texture, logger: logger, findSoundOutputs: findSoundOutputs);

  /// [http] fetches the pictures.
  static Future<LinuxPlatform> load(
    Logger logger, {
    required HttpClient http,
    Future<Mpv?> Function(Logger logger) openMpv = openMpv,
  }) async {
    final opening = openMpv(logger);
    final program = File(Platform.resolvedExecutable).parent.path;
    LicenseRegistry.addLicense(() => readPlayerLicences(Directory('$program/share/licences')));
    final computer = Computer(logger);
    final windowManager = Computer.channel.invokeMethod<String>('windowManager');
    final files = await computer.openFolders();
    return LinuxPlatform._(
      computer: computer,
      iconChoice: _showsIcons(await windowManager) ? WindowIcon(files.store, logger, reach: IconReach.onWindow) : null,
      files: files,
      http: http,
      mpv: await opening,
      texture: VideoTexture(),
      logger: logger,
    );
  }

  /// Whether anyone sees the icon of a window. On Wayland, which has no [windowManager], and in GNOME that of the installed
  /// app is all there is.
  static bool _showsIcons(String? windowManager) => windowManager != null && windowManager != 'GNOME Shell';

  final VideoTexture _texture;
  final MpvPlayer? _player;

  @override
  String get deviceName => ComputerPlatform.nameDevice(Platform.localHostname, system: 'Linux');

  @override
  final DeviceClock clock = LinuxClock();

  @override
  VideoPlayer get player => _player ?? const MissingPlayer();

  @override
  final PlaybackCapabilities capabilities;

  /// A development version leaves the neighbours alone.
  @override
  ServerDiscovery get discovery => devBridgeUrl.isEmpty ? const LinuxDiscovery() : super.discovery;

  @override
  Widget buildVideo(BuildContext context) => switch (_player) {
    MpvPlayer(:final pictureSize, :final shape) => VideoPicture(
      texture: _texture.id,
      picture: pictureSize,
      shape: shape,
    ),
    null => const ColoredBox(color: Palette.background, child: SizedBox.expand()),
  };
}
