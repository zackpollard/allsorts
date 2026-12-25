import 'package:flutter/services.dart';

import '../platform.dart';

/// Hears of them from the system, see `Links.kt`.
class HostLinks implements AppLinks {
  static const _channel = MethodChannel('client/links');

  @override
  Future<void> begin(void Function(String address) onOpen) async {
    _channel.setMethodCallHandler((call) async => onOpen(call.arguments as String));
    if (await _channel.invokeMethod<String>('begin') case final String first) {
      onOpen(first);
    }
  }
}
