import 'package:flutter/services.dart';

/// What a build for development asks of the device it runs on, by `ios/Runner/Development.swift`. Others answer nothing.
abstract final class ThisDevice {
  static const _channel = MethodChannel('client/development');

  /// Its heat, its memory and its sound, as far as an app may know.
  static Future<Map<String, Object?>> describe() async =>
      await _ask(() => _channel.invokeMapMethod<String, Object?>('describe')) ?? const {};

  /// Goes out of sight, as if somebody had left the app for the home screen.
  static Future<void> hide() => _ask(() => _channel.invokeMethod<void>('hide'));

  /// Ends the app where no app does that.
  static Future<void> close() => _ask(() => _channel.invokeMethod<void>('close'));

  /// Fails where somebody may have signed in for themselves: on a real device, unless the app was opened with `-apart`.
  static Future<void> checkMayForget() async {
    if ((await describe())['mayForget'] == false) {
      throw StateError('Somebody may be signed in here for themselves. Open the app with -apart');
    }
  }

  static Future<T?> _ask<T>(Future<T?> Function() ask) async {
    try {
      return await ask();
    } on MissingPluginException {
      return null;
    }
  }
}
