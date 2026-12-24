import 'dart:async';

import '../observable.dart';

/// Notices when nobody has touched the remote for a while.
class IdleWatch {
  IdleWatch({
    required Duration? Function() limit,
    required Duration Function() steady,
    bool Function()? canRest,
    void Function()? onFree,
  }) : _limit = limit,
       _steady = steady,
       _canRest = canRest,
       _onFree = onFree,
       _since = steady();

  /// How long is too long. Null for never.
  final Duration? Function() _limit;

  /// Goes on evenly, whatever happens to the time of day.
  final Duration Function() _steady;

  /// Whether anything happens at all when nobody is there. That is looked at with every [touch].
  final bool Function()? _canRest;

  /// Called when nothing has to be seen any more.
  final void Function()? _onFree;
  final isIdle = Observable(false);
  int _reasonsToStay = 0;

  /// Whether something has to be seen right now.
  bool get isHeldBack => _reasonsToStay > 0;

  /// Whether something on screen takes a while to read.
  bool get isRead => _readingTimes.isNotEmpty;
  final _readingTimes = <Duration>[];
  final _protections = <Duration>[];
  Timer? _timer;

  /// When someone was there for the last time, or something had to be seen.
  Duration _since;

  /// Someone is there. Returns whether nobody was until now.
  bool touch() {
    final wasIdle = isIdle.value;
    isIdle.value = false;
    _waitAnew();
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
        _waitAnew();
        if (_reasonsToStay == 0) {
          _onFree?.call();
        }
      }
    };
  }

  /// Something on screen takes a while to read, so [limit] has to pass since the last key. Not more than that,
  /// because people leave a page lying open. Goes on until the function returned is called.
  void Function() leaveTime(Duration limit) {
    _readingTimes.add(limit);
    return () => _readingTimes.remove(limit);
  }

  /// Something bright stands still on screen, so it stays no longer than [limit] after the last key, even for those who
  /// want no screensaver. Goes on until the function returned is called.
  void Function() protect(Duration limit) {
    _protections.add(limit);
    _wait();
    return () {
      if (_protections.remove(limit)) {
        _wait();
      }
    };
  }

  void stop() => _timer?.cancel();

  void _waitAnew() {
    _since = _steady();
    _wait();
  }

  /// Songs come and go while nobody is there, so what is left of the wait goes by the last key.
  void _wait() {
    _timer?.cancel();
    final limits = [?_limit(), ..._protections]..sort();
    if (limits.isNotEmpty && _reasonsToStay == 0 && (_canRest?.call() ?? true)) {
      final waited = _steady() - _since;
      final due = limits.first > waited ? limits.first : waited;
      _timer = Timer(due - waited, () => _restUnlessReading(due));
    }
  }

  /// Only once the usual time is up does it matter whether something is read.
  void _restUnlessReading(Duration waited) {
    final readingTime = _readingTimes.fold(Duration.zero, (longest, time) => time > longest ? time : longest);
    final limit = _protections.fold(readingTime, (shortest, time) => time < shortest ? time : shortest);
    if (limit <= waited) {
      return rest();
    }

    _timer = Timer(limit - waited, rest);
  }
}
