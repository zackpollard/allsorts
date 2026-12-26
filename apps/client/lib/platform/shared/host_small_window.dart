import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// What Android and iOS call picture in picture, reached through `SmallWindow.kt` and `SmallWindow.swift`.
class HostSmallWindow implements SmallWindow {
  HostSmallWindow({required this.takesApp}) {
    _channel.setMethodCallHandler((call) async => isOn.value = call.arguments as bool);
  }

  static const _channel = MethodChannel('client/small_window');

  @override
  final Observable<bool> isOn = Observable(false);

  @override
  final bool takesApp;

  @override
  Future<void> offer(Size? picture) =>
      _channel.invokeMethod('offer', picture == null ? null : [picture.width, picture.height]);

  @override
  Future<bool> enter() async => (await _channel.invokeMethod<bool>('enter'))!;

  @override
  Future<void> leave() => _channel.invokeMethod('leave');
}
