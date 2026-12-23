import 'constants.dart';
import 'observable.dart';
import 'ports.dart';

/// What time it is, for everything in the app. That is what the server says, because the clock of a TV can be off by
/// hours, and starts in 1970 on one that is kept off the internet.
class AppClock {
  AppClock(this._device);

  static final _start = DateTime.utc(1970);

  final DeviceClock _device;

  /// When the device was switched on, going by the server. Null until it has said anything.
  DateTime? _zero;

  /// Changes when the time leaps, or is read in another time zone.
  final leaps = Observable(0);

  DateTime now() => (_zero?.add(_device.uptime) ?? _device.now()).toLocal();

  /// Goes on evenly whatever happens to any clock, also while the device sleeps. Only good for how long something took.
  Duration get steady => _device.uptime;

  /// The same as a time, whose date means nothing.
  DateTime steadyNow() => _start.add(_device.uptime);

  /// The device has the time wrong, or does not know where it is.
  bool get isDeviceLost => !_device.hasTimeZone || _device.now().difference(now()).abs() >= lostClock;

  /// The server said what [time] it is, just now.
  void learn(DateTime time) {
    final leap = time.difference(now()).abs();
    // Answers take their time and know no parts of a second, which would have the clock tremble.
    if (_zero != null && leap < clockTolerance) {
      return;
    }

    _zero = time.toUtc().subtract(_device.uptime);
    if (leap >= clockTolerance) {
      leaps.value++;
    }
  }

  bool get canSetTimeZone => _device.canSetTimeZone;

  /// Null leaves it to the device.
  void setTimeZone(String? rule) {
    _device.setTimeZone(rule);
    leaps.value++;
  }
}
