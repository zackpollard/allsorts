import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// What Android calls picture-in-picture, reached through `SmallWindow.kt`.
class AndroidSmallWindow implements SmallWindow {
  AndroidSmallWindow() {
    _channel.setMethodCallHandler((call) async => isOn.value = call.arguments as bool);
  }

  static const _channel = MethodChannel('client/small_window');

  @override
  final Observable<bool> isOn = Observable(false);

  @override
  Future<void> offer(Size? picture) =>
      _channel.invokeMethod('offer', picture == null ? null : [picture.width, picture.height]);

  @override
  Future<bool> enter() async => (await _channel.invokeMethod<bool>('enter'))!;
}
