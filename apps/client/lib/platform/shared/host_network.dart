import 'package:core/core.dart';
import 'package:flutter/services.dart';

/// The way out that the system of the device has chosen, told by `Network.kt` and `WayOut.swift`.
class HostNetwork implements Network {
  HostNetwork._(Map<Object?, Object?> description) : way = Observable(_read(description)) {
    _channel.setMethodCallHandler((call) async => way.value = _read(call.arguments as Map<Object?, Object?>));
  }

  static const _channel = MethodChannel('client/network');

  static Future<HostNetwork> look() async =>
      HostNetwork._((await _channel.invokeMapMethod<Object?, Object?>('describe'))!);

  @override
  final Observable<NetworkWay> way;

  static NetworkWay _read(Map<Object?, Object?> description) =>
      (kind: NetworkKind.values.byName(description['kind']! as String), id: description['id']! as String);
}
