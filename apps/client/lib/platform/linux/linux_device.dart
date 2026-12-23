import 'package:core/core.dart';
import 'package:flutter/services.dart';

/// Where this app keeps things, as the system wants it.
typedef AppFolders = ({String data, String cache});

/// The computer, reached through `linux/runner/device.cc`.
class LinuxDevice implements OtherApps {
  const LinuxDevice(this._logger);

  static const _channel = MethodChannel('client/device');

  /// Nothing else leads out of the app. An address of a server could also name a file or a program of this computer.
  static const _webSchemes = {'http', 'https'};

  final Logger _logger;

  Future<AppFolders> findFolders() async {
    final folders = (await _channel.invokeMapMethod<String, String>('folders'))!;
    return (data: folders['data']!, cache: folders['cache']!);
  }

  Future<void> keepScreenOn({required bool isOn}) async {
    try {
      await _channel.invokeMethod<void>('keepScreenOn', isOn);
    } on PlatformException catch (error) {
      _logger.debug('The screen may go dark: ${error.message}');
    }
  }

  /// In the browser.
  @override
  Future<bool> open(Uri page) async {
    if (!_webSchemes.contains(page.scheme)) {
      return false;
    }

    try {
      await _channel.invokeMethod<void>('open', '$page');
      return true;
    } on PlatformException catch (error) {
      _logger.debug('No browser opened: ${error.message}');
      return false;
    }
  }
}
