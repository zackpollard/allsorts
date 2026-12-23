import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:core/core.dart';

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
  static final _library = DynamicLibrary.process();
  static final _allocate = _library.lookupFunction<Pointer<Void> Function(Size), Pointer<Void> Function(int)>('malloc');
  static final _release = _library.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');
  static final _read = _library.lookupFunction<Int Function(Int, Pointer<_Time>), int Function(int, Pointer<_Time>)>(
    'clock_gettime',
  );
  static final _ask = _library.lookupFunction<Long Function(Int), int Function(int)>('sysconf');
  static final _set = _library
      .lookupFunction<
        Int Function(Pointer<Uint8>, Pointer<Uint8>, Int),
        int Function(Pointer<Uint8>, Pointer<Uint8>, int)
      >('setenv');
  static final _unset = _library.lookupFunction<Int Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('unsetenv');
  static final _apply = _library.lookupFunction<Void Function(), void Function()>('tzset');

  final _time = _allocate(sizeOf<_Time>()).cast<_Time>();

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
    final name = _textOf(_variable);
    // What the environment said when the app started.
    if (rule ?? Platform.environment[_variable] case final String value) {
      final text = _textOf(value);
      _set(name, text, 1);
      _release(text.cast());
    } else {
      _unset(name);
    }
    _release(name.cast());
    _apply();
  }

  static Pointer<Uint8> _textOf(String text) {
    final bytes = utf8.encode(text);
    final copy = _allocate(bytes.length + 1).cast<Uint8>();
    copy.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..last = 0;
    return copy;
  }
}
