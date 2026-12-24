import 'dart:async';

import 'package:flutter/services.dart';

/// How it stands with the claim of this app to the sound of the device, which goes to one app at a time.
enum SoundClaim {
  ours,

  /// Another app has it and gives it back, such as a call or a voice assistant.
  lent,

  /// Another app has it for good.
  lost,
}

/// The sound of the device, reached through `Sound.kt` on Android and `Sound.swift` on an iPhone or iPad.
class DeviceSound {
  DeviceSound() {
    _channel.setMethodCallHandler((call) async => _changes.add(_read(call.arguments)));
  }

  static const _channel = MethodChannel('client/sound');

  final _changes = StreamController<SoundClaim>.broadcast(sync: true);

  /// What becomes of a claim later. Nothing comes for one that was given back.
  Stream<SoundClaim> get changes => _changes.stream;

  /// [isVideo] tells music from everything that has a picture.
  Future<SoundClaim> claim({required bool isVideo}) async =>
      _read(await _channel.invokeMethod<String>('claim', isVideo));

  Future<void> giveBack() => _channel.invokeMethod<void>('giveBack');

  static SoundClaim _read(Object? name) => SoundClaim.values.byName(name! as String);
}
