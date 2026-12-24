import 'dart:async';

import '../../platform/platform.dart';

/// What a video wants of a screen that people hold, until [giveBack]. Nothing where the device keeps that to itself.
class ScreenHold {
  ScreenHold(this._care);

  final ScreenCare? _care;
  bool _hasBars = true;
  bool _isTurned = false;

  /// Whether the device turns when it is asked to. Others only fill the screen.
  bool get canTurn => _care?.canTurn.value ?? false;

  void turn({required bool isLying}) {
    _isTurned = true;
    unawaited(_care?.turn(isLying ? ScreenTurn.lying : ScreenTurn.upright));
  }

  /// What the system has along the edges, which would stand on the picture.
  void showBars({required bool isOn}) {
    if (_care != null && _hasBars != isOn) {
      _hasBars = isOn;
      unawaited(_care.showBars(isOn: isOn));
    }
  }

  void giveBack() {
    showBars(isOn: true);
    if (_isTurned) {
      _isTurned = false;
      unawaited(_care?.turn(ScreenTurn.free));
    }
  }
}
