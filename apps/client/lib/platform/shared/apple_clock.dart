import 'posix_clock.dart';

class AppleClock extends PosixClock {
  AppleClock() : super(sinceBoot: _monotonicRaw);

  /// `CLOCK_MONOTONIC_RAW`, which also counts the time that a Mac, an iPhone or an iPad sleeps.
  static const _monotonicRaw = 4;
}
