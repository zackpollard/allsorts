import 'dart:async';

import 'platform.dart';

/// Keeps the screen of the device on for as long as anything there has to be seen.
class ScreenKeeper {
  ScreenKeeper(this._platform);

  final ClientPlatform _platform;
  int _reasons = 0;

  /// Goes on until the function returned is called.
  void Function() keepOn() {
    if (_reasons++ == 0) {
      unawaited(_platform.keepScreenOn(isOn: true));
    }
    var isOver = false;
    return () {
      if (isOver) {
        return;
      }

      isOver = true;
      if (--_reasons == 0) {
        unawaited(_platform.keepScreenOn(isOn: false));
      }
    };
  }
}
