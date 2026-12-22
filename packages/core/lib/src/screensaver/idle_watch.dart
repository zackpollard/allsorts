import 'dart:async';

import '../observable.dart';

/// Notices when nobody has touched the remote for a while.
class IdleWatch {
  IdleWatch({required Duration? Function() limit}) : _limit = limit;

  /// How long is too long. Null for never.
  final Duration? Function() _limit;
  final isIdle = Observable(false);
  int _reasonsToStay = 0;
  Timer? _timer;

  /// Someone is there. Returns whether nobody was until now.
  bool touch() {
    final wasIdle = isIdle.value;
    isIdle.value = false;
    _wait();
    return wasIdle;
  }

  /// Does not wait any longer.
  void rest() {
    _timer?.cancel();
    isIdle.value = true;
  }

  /// Something on screen has to be seen, such as a film. Goes on until the function returned is called.
  void Function() stayAwake() {
    _reasonsToStay++;
    // Not at once, because parts of the screen ask for this while they are being built.
    scheduleMicrotask(touch);
    var isOver = false;
    return () {
      if (!isOver) {
        isOver = true;
        _reasonsToStay--;
        _wait();
      }
    };
  }

  void stop() => _timer?.cancel();

  void _wait() {
    _timer?.cancel();
    final limit = _limit();
    if (limit != null && _reasonsToStay == 0) {
      _timer = Timer(limit, rest);
    }
  }
}
