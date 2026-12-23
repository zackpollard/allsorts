import 'dart:ffi';

import 'package:core/core.dart';

import 'win32.dart';

class WindowsClock implements DeviceClock {
  /// Counts on while the computer sleeps. In pieces of 100 ns, and finer than the clock that programs usually ask, which
  /// moves 64 times a second.
  static final _read = DynamicLibrary.open(
    'api-ms-win-core-realtime-l1-1-1.dll',
  ).lookupFunction<Void Function(Pointer<Uint64>), void Function(Pointer<Uint64>)>('QueryInterruptTimePrecise');

  @override
  DateTime now() => DateTime.now();

  @override
  Duration get uptime => withMemory(sizeOf<Uint64>(), (memory) {
    final count = memory.cast<Uint64>();
    _read(count);
    return Duration(microseconds: count.value ~/ 10);
  });

  /// A computer is asked for its time zone when it is set up.
  @override
  bool get hasTimeZone => true;

  /// Windows has one for all programs.
  @override
  bool get canSetTimeZone => false;

  @override
  void setTimeZone(String? rule) {}
}
