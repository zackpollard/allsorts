import 'dart:ffi';

import 'c_library.dart';
import 'posix_clock.dart';

class LinuxClock extends PosixClock {
  LinuxClock() : super(sinceBoot: _boottime);

  /// `CLOCK_BOOTTIME`
  static const _boottime = 7;

  /// `_SC_CLK_TCK`
  static const _ticks = 2;
  static final _ask = cLibrary.lookupFunction<Long Function(Int), int Function(int)>('sysconf');

  /// What the kernel counts the starts of programs in. A Samsung TV has 250 where most devices have 100.
  int get ticksPerSecond => _ask(_ticks);
}
