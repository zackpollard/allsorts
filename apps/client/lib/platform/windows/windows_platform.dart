import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../shared/computer.dart';
import '../shared/computer_platform.dart';
import '../shared/input_methods.dart';
import '../shared/lan_discovery.dart';
import '../shared/missing_player.dart';
import '../shared/mpv/mpv_capabilities.dart';
import 'account_seal.dart';
import 'closed_files.dart';
import 'windows_clock.dart';

class WindowsPlatform extends ComputerPlatform {
  WindowsPlatform._({required super.computer, required super.files, required super.http});

  /// [http] fetches the pictures.
  static Future<WindowsPlatform> load(Logger logger, {required HttpClient http}) async {
    final computer = Computer(logger, close: closeToOthers, writing: utf8.fuse(AccountSeal(logger)));
    InputMethods().follow();
    return WindowsPlatform._(computer: computer, files: await computer.openFolders(), http: http);
  }

  @override
  String get deviceName => ComputerPlatform.nameDevice(Platform.localHostname, system: 'Windows');

  @override
  final DeviceClock clock = WindowsClock();

  @override
  VideoPlayer get player => const MissingPlayer();

  @override
  ServerDiscovery get discovery => devBridgeUrl.isEmpty ? super.discovery : const NoDiscovery();

  @override
  final PlaybackCapabilities capabilities = mpvCapabilities(ComputerPlatform.withoutPlayer);

  @override
  Widget buildVideo(BuildContext context) => const ColoredBox(color: Color(0xFF000000), child: SizedBox.expand());
}
