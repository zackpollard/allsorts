import 'dart:ffi';
import 'dart:io';

import 'package:core/core.dart';

import 'c_library.dart';

/// `timespec`, whose parts are as wide as the device's processor on every Linux.
final class _Time extends Struct {
  @Long()
  external int seconds;

  @Long()
  external int nanoseconds;
}

/// The clocks of a device with Linux under it. Dart has none that goes on while the device sleeps, and no way to say
/// where it is, so this asks the C library.
class LinuxClock implements DeviceClock {
  LinuxClock();

  /// `CLOCK_BOOTTIME`
  static const _sinceBoot = 7;

  /// `_SC_CLK_TCK`
  static const _ticks = 2;
  static const _variable = 'TZ';
  static final _read = cLibrary.lookupFunction<Int Function(Int, Pointer<_Time>), int Function(int, Pointer<_Time>)>(
    'clock_gettime',
  );
  static final _ask = cLibrary.lookupFunction<Long Function(Int), int Function(int)>('sysconf');
  static final _set = cLibrary
      .lookupFunction<
        Int Function(Pointer<Uint8>, Pointer<Uint8>, Int),
        int Function(Pointer<Uint8>, Pointer<Uint8>, int)
      >('setenv');
  static final _unset = cLibrary.lookupFunction<Int Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('unsetenv');
  static final _apply = cLibrary.lookupFunction<Void Function(), void Function()>('tzset');

  final _time = allocate(sizeOf<_Time>()).cast<_Time>();

  @override
  final bool hasTimeZone = DateTime.now().timeZoneName != 'UTC';

  @override
  DateTime now() => DateTime.now();

  @override
  Duration get uptime {
    _read(_sinceBoot, _time);
    return Duration(seconds: _time.ref.seconds, microseconds: _time.ref.nanoseconds ~/ 1000);
  }

  /// What the kernel counts the starts of programs in. A Samsung TV has 250 where most devices have 100.
  int get ticksPerSecond => _ask(_ticks);

  @override
  void setTimeZone(String? rule) {
    // What the environment said when the app started.
    final value = rule ?? Platform.environment[_variable];
    withText(_variable, (name) => value == null ? _unset(name) : withText(value, (text) => _set(name, text, 1)));
    _apply();
  }
}
