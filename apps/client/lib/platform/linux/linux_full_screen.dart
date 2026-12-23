import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// Done by `linux/runner/full_screen.cc`.
class LinuxFullScreen implements FullScreen {
  LinuxFullScreen() {
    _channel.setMethodCallHandler((call) async => isOn.value = call.arguments as bool);
  }

  static const _channel = MethodChannel('client/full_screen');

  @override
  final isOn = Observable(false);

  @override
  Future<void> set({required bool isOn}) => _channel.invokeMethod<void>('set', isOn);
}
