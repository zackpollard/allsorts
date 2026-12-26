import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../../theme.dart';
import '../platform.dart';
import '../shared/apple_clock.dart';
import '../shared/computer_platform.dart';
import '../shared/input_methods.dart';
import '../shared/lan_discovery.dart';
import '../shared/missing_player.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_capabilities.dart';
import '../shared/mpv/mpv_player.dart';
import '../shared/mpv/player_licences.dart';
import '../shared/system_cast_search.dart';
import '../shared/video_hole.dart';
import '../shared/window_icon.dart';
import 'mac_computer.dart';
import 'mac_menus.dart';
import 'mpv_library.dart';
import 'video_layer.dart';

class MacPlatform extends ComputerPlatform {
  MacPlatform._({
    required this.deviceName,
    required MacComputer computer,
    required super.iconChoice,
    required super.files,
    required super.http,
    required Mpv? mpv,
    required VideoLayer video,
    required Logger logger,
  }) : _mac = computer,
       _video = video,
       _abilities = mpv?.abilities ?? ComputerPlatform.withoutPlayer,
       _player = mpv == null ? null : MpvPlayer(mpv, screen: video, logger: logger),
       super(computer: computer) {
    if (_player case final MpvPlayer player) {
      video.follow(player);
    }
  }

  /// [http] fetches the pictures.
  static Future<MacPlatform> load(
    Logger logger, {
    required HttpClient http,
    Future<Mpv?> Function(Logger logger) openMpv = openMpv,
  }) async {
    final opening = openMpv(logger);
    final program = File(Platform.resolvedExecutable).parent.parent.path;
    LicenseRegistry.addLicense(() => readPlayerLicences(Directory('$program/Resources/licences')));
    final computer = MacComputer(logger);
    InputMethods().follow();
    final (deviceName, files) = await (computer.findName(), computer.openFolders()).wait;
    final mpv = await opening;
    return MacPlatform._(
      deviceName: deviceName,
      computer: computer,
      iconChoice: WindowIcon(files.store, logger, reach: IconReach.whileOpen),
      files: files,
      http: http,
      mpv: mpv,
      video: await VideoLayer.open(),
      logger: logger,
    );
  }

  final MacComputer _mac;
  final VideoLayer _video;
  final MpvAbilities _abilities;
  final MpvPlayer? _player;

  @override
  final String deviceName;

  @override
  final DeviceClock clock = AppleClock();

  @override
  VideoPlayer get player => _player ?? const MissingPlayer();

  @override
  Observable<bool> get hasWindow => _mac.hasWindow;

  @override
  WhileHidden get whileHidden => hasWindow.value ? super.whileHidden : WhileHidden.music;

  @override
  final AppMenus menus = MacMenus();

  @override
  PlaybackCapabilities get capabilities => mpvCapabilities(_abilities, hdr: _video.hdr);

  /// Each build is another app to a Mac, which would ask every time whether this one may look around at home.
  @override
  ServerDiscovery get discovery => devBridgeUrl.isEmpty ? super.discovery : const NoDiscovery();

  /// The system looks, as on an iPhone, and says so when the owner of the Mac does not want that.
  @override
  late final CastSearch castSearch = SystemCastSearch(
    isHereOnly: devBridgeUrl.isNotEmpty,
    openSettings: _mac.openSettings,
  );

  @override
  Widget buildVideo(BuildContext context) => switch (_player) {
    MpvPlayer(:final pictureSize, :final shape) => VideoHole(
      picture: pictureSize,
      shape: shape,
      onFrame: _video.moveTo,
    ),
    null => const ColoredBox(color: Palette.background, child: SizedBox.expand()),
  };
}
