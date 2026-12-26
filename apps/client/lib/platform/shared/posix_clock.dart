import 'dart:ffi';
import 'dart:io';

import 'package:core/core.dart';

import 'c_library.dart';

/// `timespec`, whose parts are as wide as the device's processor.
final class _Time extends Struct {
  @Long()
  external int seconds;

  @Long()
  external int nanoseconds;
}

/// The clocks of a device whose C library is that of a Unix. Dart has none that goes on while the device sleeps, and no
/// way to say where it is.
class PosixClock implements DeviceClock {
  /// With a [rule] for where the device is, in case its C library does not know that.
  PosixClock({required int sinceBoot, String? rule})
    : _sinceBoot = sinceBoot,
      _rule = _isLost ? rule : null,
      hasTimeZone = rule != null || !_isLost {
    if (_rule != null) {
      setTimeZone(null);
    }
  }

  static bool get _isLost => DateTime.now().timeZoneName == 'UTC';

  static const _variable = 'TZ';
  static final _read = cLibrary.lookupFunction<Int Function(Int, Pointer<_Time>), int Function(int, Pointer<_Time>)>(
    'clock_gettime',
  );
  static final _set = cLibrary
      .lookupFunction<
        Int Function(Pointer<Uint8>, Pointer<Uint8>, Int),
        int Function(Pointer<Uint8>, Pointer<Uint8>, int)
      >('setenv');
  static final _unset = cLibrary.lookupFunction<Int Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('unsetenv');
  static final _apply = cLibrary.lookupFunction<Void Function(), void Function()>('tzset');

  /// The number of the clock that goes on from when the device was started. Every system has its own.
  final int _sinceBoot;
  final String? _rule;
  final _time = allocate(sizeOf<_Time>()).cast<_Time>();

  @override
  final bool hasTimeZone;

  @override
  DateTime now() => DateTime.now();

  @override
  Duration get uptime {
    _read(_sinceBoot, _time);
    return Duration(seconds: _time.ref.seconds, microseconds: _time.ref.nanoseconds ~/ 1000);
  }

  @override
  bool get canSetTimeZone => true;

  @override
  void setTimeZone(String? rule) {
    // The last is what the environment said when the app started.
    final value = rule ?? _rule ?? Platform.environment[_variable];
    withText(_variable, (name) => value == null ? _unset(name) : withText(value, (text) => _set(name, text, 1)));
    _apply();
  }
}
