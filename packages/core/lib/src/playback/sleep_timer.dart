import '../constants.dart';
import '../observable.dart';

/// When to stop playing, for people who fall asleep over it.
sealed class SleepPlan {
  const SleepPlan();
}

class SleepAt extends SleepPlan {
  const SleepAt(this.time);

  final DateTime time;
}

/// Once what plays now is over.
class SleepAfterThis extends SleepPlan {
  const SleepAfterThis();
}

/// Knows whether it is time to stop.
class SleepTimer {
  SleepTimer({required DateTime Function() now}) : _now = now;

  final DateTime Function() _now;

  /// Null while nobody asked for it.
  final plan = Observable<SleepPlan?>(null);

  /// Someone put the last minute's question away, and still wants to sleep.
  bool _isWarningHidden = false;

  bool get isAfterThis => plan.value is SleepAfterThis;

  /// Until it stops. Below zero when nobody looked in time. Null when it depends on what plays, or never stops.
  Duration? get left => switch (plan.value) {
    SleepAt(:final time) => time.difference(_now()),
    _ => null,
  };

  /// Null while it is not yet worth a question.
  int? get secondsToWarn => switch (left) {
    final Duration left when left <= sleepWarning && !_isWarningHidden => (left.inMilliseconds / 1000).ceil(),
    _ => null,
  };

  void stopIn(Duration time) {
    _isWarningHidden = false;
    plan.value = SleepAt(_now().add(time));
  }

  void stopAfterThis() => plan.value = const SleepAfterThis();

  void extend() => stopIn((left ?? Duration.zero) + sleepExtension);

  void hideWarning() => _isWarningHidden = true;

  void cancel() => plan.value = null;

  bool get _isOver => switch (left) {
    final Duration left => left <= Duration.zero,
    null => false,
  };

  /// For when someone starts or stops something. "This" was what is not on any more, and when the time came while
  /// nothing played, whoever is there now is awake.
  void forgetPast() => isAfterThis || _isOver ? cancel() : null;

  /// Whether to stop now, which it says once. When the TV was off as the time came, whoever is there now is awake.
  bool takeDue() {
    if (!_isOver) {
      return false;
    }

    final isRecent = left! > -sleepGrace;
    cancel();
    return isRecent;
  }
}
