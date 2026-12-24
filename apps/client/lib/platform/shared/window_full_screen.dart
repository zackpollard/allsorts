import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// The window of a computer, which the program around the app makes: `linux/runner/full_screen.cc` on Linux.
class WindowFullScreen implements FullScreen {
  WindowFullScreen({Observable<bool>? hasWindow}) : _hasWindow = hasWindow {
    _channel.setMethodCallHandler((call) async {
      if (_isThere) {
        isOn.value = call.arguments as bool;
      }
    });
  }

  static const _channel = MethodChannel('client/full_screen');

  @override
  final isOn = Observable(false);

  /// Null where the app ends with its window. A Mac says of one that is closed that it no longer fills the screen, but
  /// it comes back as it was.
  final Observable<bool>? _hasWindow;

  bool get _isThere => _hasWindow?.value ?? true;

  @override
  Future<void> set({required bool isOn}) {
    if (!_isThere) {
      this.isOn.value = isOn;
    }
    return _channel.invokeMethod('set', isOn);
  }
}
