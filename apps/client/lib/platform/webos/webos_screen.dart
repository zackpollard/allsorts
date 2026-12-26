import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'tv_services.dart';

/// The screen of the TV: whether it is on, and its own screensaver.
class WebosScreen {
  WebosScreen(this._services, {required String appId, required Logger logger})
    : _name = '$appId.video',
      _logger = logger {
    // Open projects for LG ask the first, and a TV with webOS 11.2.0 refused that to an app. The other one LG's own engine asks.
    for (final way in const [_power, '${_power}2']) {
      _services.follow('$way/getPowerState', const {}, onAnswer: _onState);
    }
    // It is there for as long as the program.
    AppLifecycleListener(onHide: () => _isBehind = true, onShow: _onSeen, onResume: _onSeen);
  }

  static const _power = 'com.webos.service.tvpower/power';

  /// The TV looks off, and may go on underneath, so that it is there at once the next time. With the picture alone switched
  /// off, as for music, or behind the TV's own screensaver it is still on.
  static const _off = {'Active Standby', 'Suspend', 'Power Off'};

  final TvServices _services;
  final Logger _logger;

  /// The TV asks every program by its name.
  final String _name;
  bool _isAsked = false;
  bool _isKept = false;
  bool _isOn = true;
  String? _state;
  bool _isBehind = false;

  /// Whether it can show the app: false once it is off, and until it is on with the app in front. Stays true on a TV that does
  /// not say.
  final hasApp = Observable(true);

  void _onState(TvAnswer answer) {
    final state = answer['state'];
    if (state is! String) {
      return;
    }

    if (state != _state) {
      _logger.debug('The TV says that it is $state');
      _state = state;
    }
    _isOn = !_off.contains(state);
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
