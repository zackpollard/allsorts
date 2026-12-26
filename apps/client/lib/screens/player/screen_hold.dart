import 'dart:async';

import '../../platform/platform.dart';
import 'video_hand.dart';

/// What a page that fills the screen, such as a video, wants of one that people hold, until [giveBack]. Nothing where the
/// device keeps that to itself.
class ScreenHold {
  ScreenHold(this._care) : _hasBars = _open.lastOrNull?._hasBars ?? true {
    if (_care != null) {
      _open.add(this);
    }
  }

  /// Of every page that wants something. The last one has its way with the bars, and once it is gone the one before it.
  static final _open = <ScreenHold>[];

  final ScreenCare? _care;
  bool _hasBars;
  bool _isTurned = false;

  /// Whether somebody had it turned to its side here. Whoever sees it upright again sets this back.
  bool isLaid = false;
  bool _isLit = false;

  /// Whether the device turns when it is asked to. Others only fill the screen.
  bool get canTurn => _care?.canTurn.value ?? false;

  void turn({required bool isLying}) {
    _isTurned = true;
    isLaid = isLying;
    unawaited(_care?.turn(isLying ? ScreenTurn.lying : ScreenTurn.upright));
  }

  /// What the system has along the edges, which would stand on the picture.
  void showBars({required bool isOn}) {
    if (_care != null && _hasBars != isOn) {
      _hasBars = isOn;
      if (_open.lastOrNull == this) {
        unawaited(_care.showBars(isOn: isOn));
      }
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
    final hadItsWay = _open.lastOrNull == this;
    _open.remove(this);
    final hasBars = _open.lastOrNull?._hasBars ?? true;
    if (hadItsWay && hasBars != _hasBars) {
      unawaited(_care?.showBars(isOn: hasBars));
    }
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
