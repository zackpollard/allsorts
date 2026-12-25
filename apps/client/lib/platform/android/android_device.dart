import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../../app_icon.dart';
import '../platform.dart';

/// What a device says about itself.
class AndroidFacts {
  AndroidFacts.of(Map<String, Object?> description)
    : name = _choose(
        given: description['givenName'] as String?,
        maker: description['maker']! as String,
        model: description['model']! as String,
      ),
      version = description['version']! as String,
      build = description['build']! as String,
      memory = description['memory']! as int,
      data = description['data']! as String,
      cache = description['cache']! as String,
      hasYouTube = description['hasYouTube']! as bool,
      hasSmallWindow = description['hasSmallWindow']! as bool,
      hasCamera = description['hasCamera']! as bool,
      car = switch (description['car']) {
        final String state => CarState.values.byName(state),
        _ => null,
      },
      isComingBack = description['isComingBack']! as bool;

  /// As its owner calls it, or else its maker does. Some makers have themselves in the name of the model.
  final String name;

  /// Of Android, such as 7.1.2.
  final String version;

  /// Everything that runs on it, down to the day it was built.
  final String build;

  /// In bytes, for all apps together.
  final int memory;

  /// Folders that no other app gets into. The system never copies the first one to anywhere else, and may empty the
  /// second one whenever it needs the room.
  final String data;
  final String cache;

  final bool hasYouTube;

  /// Whether a video can go on in a small one in front of other apps.
  final bool hasSmallWindow;
  final bool hasCamera;

  /// Null on a TV, which no car has.
  final CarState? car;

  /// Whether Android ended the app behind the back of whoever opens it now.
  final bool isComingBack;

  static String _choose({required String? given, required String maker, required String model}) {
    if (given != null && given.trim().isNotEmpty) {
      return given.trim();
    }

    return model.toLowerCase().startsWith(maker.toLowerCase()) ? model : '$maker $model';
  }
}

/// The device, reached through `Device.kt`.
class AndroidDevice {
  const AndroidDevice();

  static const _channel = MethodChannel('client/device');

  Future<AndroidFacts> describe() async =>
      AndroidFacts.of((await _channel.invokeMapMethod<String, Object?>('describe'))!);

  Future<void> keepScreenOn({required bool isOn}) => _channel.invokeMethod<void>('keepScreenOn', isOn);

  Future<AppIcon> findIcon() async => AppIcon.values.byName((await _channel.invokeMethod<String>('icon'))!);

  Future<void> showIcon(AppIcon icon) => _channel.invokeMethod('showIcon', icon.name);

  /// The YouTube app knows its own pages only.
  Future<bool> openInYouTube(Uri page) async => (await _channel.invokeMethod<bool>('openInYouTube', '$page'))!;

  /// In the app that a page belongs to, or else in the browser.
  Future<bool> open(Uri page) async => (await _channel.invokeMethod<bool>('open', '$page'))!;
}

/// What a TV opens: videos in its YouTube app, and nothing else.
class TvYouTube implements OtherApps {
  const TvYouTube(this._device);

  final AndroidDevice _device;

  @override
  Future<bool> open(Uri page) => _device.openInYouTube(page);
}

/// What a phone or tablet opens: every page of the web.
class PagesElsewhere implements OtherApps {
  const PagesElsewhere(this._device);

  final AndroidDevice _device;

  @override
  Future<bool> open(Uri page) => _device.open(page);
}
