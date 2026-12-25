import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// The car whose screen the app is on, told by `CarWatch.kt` where that is its own, and by `CarScreen.kt` where a phone brings
/// the app to it.
class AndroidCar implements Car {
  AndroidCar(this.state) {
    _channel.setMethodCallHandler((call) async => state.value = CarState.values.byName(call.arguments as String));
  }

  static const _channel = MethodChannel('client/car');

  @override
  final Observable<CarState> state;

  @override
  void ask() {
    if (state.value == CarState.still) {
      unawaited(_channel.invokeMethod<void>('ask'));
      // Android shows no picture before it has heard that. When the phone moves right now, it says so next.
      state.value = CarState.parked;
    }
  }
}
