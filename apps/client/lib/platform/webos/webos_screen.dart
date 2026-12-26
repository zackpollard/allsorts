import 'dart:async';

import 'package:core/core.dart';

import 'tv_services.dart';

/// The screen of the TV: whether it is on, and its own screensaver.
class WebosScreen {
  WebosScreen(this._services, {required String appId}) : _name = '$appId.video' {
    _services.follow('$_power/getPowerState', const {}, onAnswer: _onState);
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

  /// Stays true on a TV that does not say.
  final isOn = Observable(true);

  void _onState(TvAnswer answer) => isOn.value = !_off.contains(answer['state']);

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
