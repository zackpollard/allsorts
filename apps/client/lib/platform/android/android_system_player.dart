import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// The lock screen, the player among the notices, headphones and whatever else Android lets begin the music, all behind
/// `Outside.kt`.
class AndroidSystemPlayer implements SystemPlayer {
  static const _channel = MethodChannel('client/system_player');

  /// What was asked for before this is kept until then.
  @override
  void answer({required Future<bool> Function() onGoOn, required Future<void> Function() onRest}) {
    _channel.setMethodCallHandler(
      (call) => switch (call.method) {
        'goOn' => onGoOn(),
        'rest' => onRest(),
        _ => throw MissingPluginException(call.method),
      },
    );
    unawaited(_channel.invokeMethod<void>('ready'));
  }

  @override
  Future<void> remember(PlayingTitle? title) => _channel.invokeMethod('remember', switch (title) {
    PlayingTitle(:final name, :final detail, :final picture) => {'name': name, 'detail': detail, 'picture': picture},
    null => null,
  });

  @override
  Future<void> noteVideo({required bool isOn}) => _channel.invokeMethod('video', isOn);
}
