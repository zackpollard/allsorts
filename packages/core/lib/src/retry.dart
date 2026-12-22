import 'dart:async';
import 'dart:math';

import 'constants.dart';

/// Tries something until it works, with a longer pause after each failure. Only the last thing begun counts.
class Retry {
  int _run = 0;
  int _failures = 0;
  Timer? _pause;

  /// [attempt] returns whether it worked, or is not worth trying again.
  void begin(Future<bool> Function() attempt) {
    cancel();
    _failures = 0;
    unawaited(_try(attempt, _run));
  }

  void cancel() {
    _run++;
    _pause?.cancel();
  }

  Future<void> _try(Future<bool> Function() attempt, int run) async {
    if (await attempt() || run != _run) {
      return;
    }

    final delay = reconnectDelays[min(_failures++, reconnectDelays.length - 1)];
    _pause = Timer(delay, () => unawaited(_try(attempt, run)));
  }
}
