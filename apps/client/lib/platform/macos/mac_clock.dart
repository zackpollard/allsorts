import '../shared/posix_clock.dart';

class MacClock extends PosixClock {
  MacClock() : super(sinceBoot: _monotonicRaw);

  /// `CLOCK_MONOTONIC_RAW`, which also counts the time that a Mac sleeps.
  static const _monotonicRaw = 4;
}
