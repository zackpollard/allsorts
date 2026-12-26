import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// The screen of a phone or tablet, reached through `ScreenCare.kt` and `ScreenCare.swift`.
class HostScreenCare implements ScreenCare {
  HostScreenCare._(Map<Object?, Object?> description)
    : canTurn = Observable(description['canTurn']! as bool),
      volume = description['hasVolume']! as bool ? const _Volume() : null {
    _channel.setMethodCallHandler(
      (call) async => canTurn.value = (call.arguments as Map<Object?, Object?>)['canTurn']! as bool,
    );
  }

  static const _channel = MethodChannel('client/screen');

  static Future<HostScreenCare> look() async =>
      HostScreenCare._((await _channel.invokeMapMethod<Object?, Object?>('describe'))!);

  @override
  final Observable<bool> canTurn;

  @override
  Future<void> turn(ScreenTurn turn) => _channel.invokeMethod('turn', turn.name);

  @override
  Future<void> showBars({required bool isOn}) => _channel.invokeMethod('showBars', isOn);

  @override
  Future<double> getBrightness() async => (await _channel.invokeMethod<double>('getBrightness'))!;

  @override
  Future<void> setBrightness(double? brightness) => _channel.invokeMethod('setBrightness', brightness);

  @override
  final DeviceVolume? volume;
}

class _Volume implements DeviceVolume {
  const _Volume();

  @override
  Future<double> get() async => (await HostScreenCare._channel.invokeMethod<double>('getVolume'))!;

  @override
  Future<void> set(double volume) => HostScreenCare._channel.invokeMethod('setVolume', volume);

  @override
  bool get lendsKeys => true;
}
