import 'package:flutter/services.dart';

import '../platform.dart';

/// Has the device ask for it, see `PictureChooser.kt` and `PictureChooser.swift`.
class HostPictureChooser implements PictureChooser {
  const HostPictureChooser({required this.hidesApp});

  @override
  final bool hidesApp;

  static const _channel = MethodChannel('client/chooser');

  @override
  Future<Uint8List?> choose() => _ask(() => _channel.invokeMethod<Uint8List>('choose'));

  @override
  Future<Uint8List> pack(Uint8List pixels, {required int side}) async =>
      (await _ask(() => _channel.invokeMethod<Uint8List>('pack', {'pixels': pixels, 'side': side})))!;

  static Future<Uint8List?> _ask(Future<Uint8List?> Function() ask) async {
    try {
      return await ask();
    } on PlatformException catch (error) {
      throw PictureFailure(error.message ?? error.code);
    }
  }
}
