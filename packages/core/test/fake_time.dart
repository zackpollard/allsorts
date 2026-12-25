import 'dart:async';

/// Runs code whose timers and clock move only when told to.
class FakeTime {
  final _start = DateTime.utc(2026);
  final _timers = <_FakeTimer>[];
  Duration _elapsed = Duration.zero;

  DateTime now() => _start.add(_elapsed);

  /// How many timers go on for ever unless somebody ends them.
  int get repeating => _timers.where((timer) => timer.isActive && timer._every != null).length;

  Future<T> run<T>(Future<T> Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) => _add(duration, (_) => zone.run(callback)),
      createPeriodicTimer: (self, parent, zone, duration, callback) =>
          _add(duration, (timer) => zone.run(() => callback(timer)), every: duration),
    ),
  );

  Timer _add(Duration duration, void Function(Timer) callback, {Duration? every}) {
    final timer = _FakeTimer(_elapsed + duration, callback, every);
    _timers.add(timer);
    return timer;
  }

  /// Fires whatever is due on the way, in order, and lets the work it starts finish.
  Future<void> pass(Duration duration) async {
    final end = _elapsed + duration;
    await settle();
    while (true) {
      _timers.removeWhere((timer) => !timer.isActive);
      final due = _timers.where((timer) => timer.at <= end).toList()..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) {
        break;
      }

      _elapsed = due.first.at > _elapsed ? due.first.at : _elapsed;
      due.first.fire();
      await settle();
    }
    _elapsed = end;
  }

  /// Futures only. Timers wait for [pass].
  Future<void> settle() async {
    for (var i = 0; i < 300; i++) {
      await Future<void>.microtask(() {});
    }
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this.at, this._callback, this._every);

  Duration at;
  final void Function(Timer) _callback;
  final Duration? _every;
  bool _isActive = true;
  int _ticks = 0;

  @override
  bool get isActive => _isActive;

  @override
  int get tick => _ticks;

  @override
  void cancel() => _isActive = false;

  void fire() {
    _ticks++;
    if (_every case final Duration every) {
      at += every;
    } else {
      _isActive = false;
    }
    _callback(this);
  }
}
