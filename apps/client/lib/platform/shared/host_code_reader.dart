import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../platform.dart';

/// Has the device look, see `CodeReader.kt`.
class HostCodeReader implements CodeReader {
  HostCodeReader() {
    _channel.setMethodCallHandler(_hear);
  }

  static const _channel = MethodChannel('client/codes');

  void Function(String text)? _onCode;
  void Function()? _onEnd;
  Observable<int>? _quarters;

  Future<void> _hear(MethodCall call) async {
    switch (call.method) {
      case 'code':
        _onCode?.call(call.arguments as String);
      case 'turn':
        _quarters?.value = call.arguments as int;
      case 'end':
        final onEnd = _onEnd;
        _forget();
        onEnd?.call();
    }
  }

  void _forget() {
    _onCode = _onEnd = null;
    _quarters = null;
  }

  @override
  Future<bool> isAllowed() async => (await _channel.invokeMethod<bool>('isAllowed'))!;

  @override
  Future<CameraAnswer> ask() async => CameraAnswer.values.byName((await _channel.invokeMethod<String>('ask'))!);

  @override
  Future<void> openSettings() => _channel.invokeMethod('openSettings');

  @override
  Future<CameraPicture> open({required void Function(String text) onCode, required void Function() onEnd}) async {
    _onCode = onCode;
    _onEnd = onEnd;
    final Map<Object?, Object?> picture;
    try {
      picture = (await _channel.invokeMapMethod<Object?, Object?>('open'))!;
    } on PlatformException catch (error) {
      throw CameraFailure(error.message ?? error.code);
    }

    final quarters = _quarters = Observable(picture['quarters']! as int);
    return CameraPicture(
      id: picture['picture']! as int,
      size: Size((picture['width']! as int).toDouble(), (picture['height']! as int).toDouble()),
      quarters: quarters,
    );
  }

  @override
  Future<void> close() {
    _forget();
    return _channel.invokeMethod('close');
  }
}
