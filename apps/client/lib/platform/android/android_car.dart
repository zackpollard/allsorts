import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// The car that has the app on its own screen, told by `CarWatch.kt`.
class AndroidCar {
  AndroidCar._(String state) : state = Observable(CarState.values.byName(state)) {
    _channel.setMethodCallHandler((call) async => this.state.value = CarState.values.byName(call.arguments as String));
  }

  static const _channel = MethodChannel('client/car');

  static Future<AndroidCar> look() async => AndroidCar._((await _channel.invokeMethod<String>('describe'))!);

  final Observable<CarState> state;
}
