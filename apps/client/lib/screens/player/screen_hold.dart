import 'dart:async';

import '../../platform/platform.dart';
import 'video_hand.dart';

/// What a video wants of a screen that people hold, until [giveBack]. Nothing where the device keeps that to itself.
class ScreenHold {
  ScreenHold(this._care);

  final ScreenCare? _care;
  bool _hasBars = true;
  bool _isTurned = false;
  bool _isLit = false;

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

  /// How bright it is meanwhile, from 0 to 1. Null where that is not for apps to say.
  HandLevel? get brightness => switch (_care) {
    final ScreenCare care => (
      get: care.getBrightness,
      set: (level) {
        _isLit = true;
        unawaited(care.setBrightness(level));
      },
    ),
    null => null,
  };

  void giveBack() {
    showBars(isOn: true);
    if (_isTurned) {
      _isTurned = false;
      unawaited(_care?.turn(ScreenTurn.free));
    }
    if (_isLit) {
      _isLit = false;
      unawaited(_care?.setBrightness(null));
    }
  }
}
