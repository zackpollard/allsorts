import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// The car whose screen the app is on, told by `CarWatch.kt` where that is its own, and by `CarScreen.kt` where a phone brings
/// the app to it.
class AndroidCar {
  AndroidCar(this.state) {
    const MethodChannel(
      'client/car',
    ).setMethodCallHandler((call) async => state.value = CarState.values.byName(call.arguments as String));
  }

  final Observable<CarState> state;
}
