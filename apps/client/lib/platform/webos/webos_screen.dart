import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'tv_services.dart';

/// The screen of the TV: whether it is on, and its own screensaver.
class WebosScreen {
  WebosScreen(this._services, {required String appId}) : _name = '$appId.video' {
    _services.follow('$_power/getPowerState', const {}, onAnswer: _onState);
    // It is there for as long as the program.
    AppLifecycleListener(onHide: () => _isBehind = true, onShow: _onSeen, onResume: _onSeen);
  }

  static const _power = 'com.webos.service.tvpower/power';

  /// The TV looks off, and may go on underneath, so that it is there at once the next time. With the picture alone switched
  /// off, as for music, or behind the TV's own screensaver it is still on.
  static const _off = {'Active Standby', 'Suspend', 'Power Off'};

  final TvServices _services;

  /// The TV asks every program by its name.
  final String _name;
  bool _isAsked = false;
  bool _isKept = false;
  bool _isOn = true;
  bool _isBehind = false;

  /// Whether it can show the app: false once it is off, and until it is on with the app in front. Stays true on a TV that does
  /// not say.
  final hasApp = Observable(true);

  void _onState(TvAnswer answer) {
    _isOn = !_off.contains(answer['state']);
    if (!_isOn || !_isBehind) {
      hasApp.value = _isOn;
    }
  }

  void _onSeen() {
    _isBehind = false;
    hasApp.value = _isOn;
  }

  /// From the first time on the TV asks before each start of its screensaver.
  void keepOn({required bool isOn}) {
    _isKept = isOn;
    if (isOn && !_isAsked) {
      _isAsked = true;
      _services.follow('$_power/registerScreenSaverRequest', {'clientName': _name}, onAnswer: _onScreensaver);
    }
  }

  void _onScreensaver(TvAnswer question) {
    if (question['timestamp'] case final Object time) {
      unawaited(
        _services.ask('$_power/responseScreenSaverRequest', {'clientName': _name, 'ack': !_isKept, 'timestamp': time}),
      );
    }
  }
}
