import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// What is around the app at the moment, told by `ios/Runner/Surroundings.swift`.
class Surroundings {
  Surroundings._(Map<Object?, Object?> description)
    : atHand = Observable(_readAtHand(description)),
      windowButtons = Observable(_readWindowButtons(description)) {
    _channel.setMethodCallHandler((call) async {
      final changed = call.arguments as Map<Object?, Object?>;
      atHand.value = _readAtHand(changed);
      windowButtons.value = _readWindowButtons(changed);
    });
  }

  static const _channel = MethodChannel('client/surroundings');

  static Future<Surroundings> look() async =>
      Surroundings._((await _channel.invokeMapMethod<Object?, Object?>('describe'))!);

  final Observable<AtHand> atHand;

  /// On an iPad that shows apps in windows. An iPhone has none.
  final Observable<Rect?> windowButtons;

  static AtHand _readAtHand(Map<Object?, Object?> description) =>
      (touch: true, pointer: description['hasPointer']! as bool, keyboard: description['hasKeyboard']! as bool);

  static Rect? _readWindowButtons(Map<Object?, Object?> description) => switch (description['windowButtons']) {
    [final double left, final double top, final double width, final double height] => Rect.fromLTWH(
      left,
      top,
      width,
      height,
    ),
    _ => null,
  };
}
