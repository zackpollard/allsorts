import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../constants.dart';
import '../../theme.dart';
import '../platform.dart';
import '../shared/computer.dart';
import '../shared/computer_platform.dart';
import '../shared/input_methods.dart';
import '../shared/lan_discovery.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_capabilities.dart';
import '../shared/mpv/mpv_player.dart';
import '../shared/mpv/player_licences.dart';
import '../shared/window_icon.dart';
import 'account_seal.dart';
import 'closed_files.dart';
import 'late_player.dart';
import 'mpv_library.dart';
import 'video_layer.dart';
import 'windows_clock.dart';
import 'windows_discovery.dart';

class WindowsPlatform extends ComputerPlatform {
  WindowsPlatform._({
    required super.computer,
    required super.iconChoice,
    required super.files,
    required super.http,
    required VideoLayer layer,
    required this.player,
    required this.isComingBack,
  }) : _layer = layer;

  /// By then the first page is there. Whoever plays something sooner has it loaded sooner.
  static const _patience = Duration(seconds: 2);

  /// [http] fetches the pictures.
  static Future<WindowsPlatform> load(
    Logger logger, {
    required HttpClient http,
    Future<Mpv?> Function(Logger logger) openMpv = openMpv,
  }) async {
    final program = File(Platform.resolvedExecutable).parent.path;
    LicenseRegistry.addLicense(() => readPlayerLicences(Directory('$program\\licences')));
    final computer = Computer(logger, close: closeToOthers, writing: utf8.fuse(AccountSeal(logger)));
    InputMethods().follow();
    final files = await computer.openFolders();
    final layer = VideoLayer(shaders: Directory('${files.cache.path}\\shaders'));
    await layer.findHdr();
    final isComingBack = (await Computer.channel.invokeMethod<bool>('isComingBack'))!;
    final player = LatePlayer(
      () async => switch (await openMpv(logger)) {
        final Mpv mpv => MpvPlayer(mpv, screen: layer, logger: logger),
        null => null,
      },
    );
    Timer(_patience, player.load);
    return WindowsPlatform._(
      computer: computer,
      iconChoice: WindowIcon(files.store, logger, reach: IconReach.everywhere),
      files: files,
      http: http,
      layer: layer,
      player: player,
      isComingBack: isComingBack,
    );
  }

  final VideoLayer _layer;

  @override
  String get deviceName => ComputerPlatform.nameDevice(Platform.localHostname, system: 'Windows');

  @override
  final DeviceClock clock = WindowsClock();

  @override
  final LatePlayer player;

  /// The app starts itself anew when the driver of the graphics chip has, because Flutter then draws no more.
  @override
  final bool isComingBack;

  @override
  Observable<bool> get hasSoundOutput => player.hasSoundOutput;

  @override
  ServerDiscovery get discovery => devBridgeUrl.isEmpty ? const WindowsDiscovery() : const NoDiscovery();

  late final _ordinary = mpvCapabilities(ownAbilities);
  late final _inHdr = mpvCapabilities(ownAbilities, hdr: const [VideoRangeType.hdr10, VideoRangeType.hlg]);

  /// Windows has a switch for HDR, and the window may go to another display.
  @override
  PlaybackCapabilities get capabilities => _layer.isInHdr ? _inHdr : _ordinary;

  @override
  Widget buildVideo(BuildContext context) => ValueListenableBuilder(
    valueListenable: player.loaded,
    builder: (context, player, _) => switch (player) {
      MpvPlayer(:final pictureSize, :final shape) => LayeredVideo(layer: _layer, picture: pictureSize, shape: shape),
      null => const ColoredBox(color: Palette.background, child: SizedBox.expand()),
    },
  );
}
