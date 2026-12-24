import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../platform.dart';
import '../shared/computer_platform.dart';
import '../shared/input_methods.dart';
import '../shared/lan_discovery.dart';
import '../shared/missing_player.dart';
import '../shared/mpv/mpv_capabilities.dart';
import 'mac_clock.dart';
import 'mac_computer.dart';
import 'mac_menus.dart';

class MacPlatform extends ComputerPlatform {
  MacPlatform._({required this.deviceName, required MacComputer computer, required super.files, required super.http})
    : _mac = computer,
      super(computer: computer);

  /// [http] fetches the pictures.
  static Future<MacPlatform> load(Logger logger, {required HttpClient http}) async {
    final computer = MacComputer(logger);
    InputMethods().follow();
    final (deviceName, files) = await (computer.findName(), computer.openFolders()).wait;
    return MacPlatform._(deviceName: deviceName, computer: computer, files: files, http: http);
  }

  final MacComputer _mac;

  @override
  final String deviceName;

  @override
  final DeviceClock clock = MacClock();

  @override
  VideoPlayer get player => const MissingPlayer();

  @override
  Observable<bool> get hasWindow => _mac.hasWindow;

  @override
  WhileHidden get whileHidden => hasWindow.value ? super.whileHidden : WhileHidden.music;

  @override
  final AppMenus menus = MacMenus();

  @override
  final PlaybackCapabilities capabilities = mpvCapabilities(ComputerPlatform.withoutPlayer);

  /// Each build is another app to a Mac, which would ask every time whether this one may look around at home.
  @override
  ServerDiscovery get discovery => devBridgeUrl.isEmpty ? super.discovery : const NoDiscovery();

  @override
  Widget buildVideo(BuildContext context) => const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand());
}
