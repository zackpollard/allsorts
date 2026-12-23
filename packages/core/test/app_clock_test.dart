import 'package:core/core.dart';
import 'package:test/test.dart';

class _Device implements DeviceClock {
  DateTime time = DateTime.utc(1970, 1, 1, 0, 3);
  String? timeZone;

  @override
  Duration uptime = const Duration(minutes: 3);

  @override
  bool hasTimeZone = true;

  @override
  bool canSetTimeZone = true;

  @override
  DateTime now() => time;

  @override
  void setTimeZone(String? rule) => timeZone = rule;

  void pass(Duration duration) {
    uptime += duration;
    time = time.add(duration);
  }
}

void main() {
  final evening = DateTime.utc(2026, 12, 22, 20);
  late _Device device;
  late AppClock sut;
  late int leaps;
  setUp(() {
    device = _Device();
    sut = AppClock(device);
    leaps = 0;
    sut.leaps.listen((_) => leaps++);
  });

  DateTime tell() => sut.now().toUtc();

  test('goes by the device until the server has said anything', () {
    expect(tell(), device.time);
    expect(sut.isDeviceLost, isFalse);
  });

  test('goes by the server from then on', () {
    sut.learn(evening);

    expect(tell(), evening);
    expect(sut.now().isUtc, isFalse);
    expect(leaps, 1);
    expect(sut.isDeviceLost, isTrue);
  });

  test('goes on evenly, also when the device is set', () {
    sut.learn(evening);
    device
      ..pass(const Duration(hours: 8))
      ..time = DateTime.utc(2026);

    expect(tell(), evening.add(const Duration(hours: 8)));
    expect(sut.steady, const Duration(hours: 8, minutes: 3));
    expect(sut.steadyNow().difference(DateTime.utc(1970)), sut.steady);
  });

  for (final (name, off, expected, isLeap) in [
    ('does not tremble with every answer', const Duration(seconds: 2), Duration.zero, false),
    ('is set again when it is off', const Duration(seconds: 20), const Duration(seconds: 20), true),
    ('is set back as well', const Duration(hours: -1), const Duration(hours: -1), true),
  ]) {
    test(name, () {
      sut.learn(evening);
      leaps = 0;

      sut.learn(evening.add(off));

      expect(tell(), evening.add(expected));
      expect(leaps, isLeap ? 1 : 0);
    });
  }

  test('says nothing of a leap when the device had it right', () {
    device.time = evening;

    sut.learn(evening.add(const Duration(seconds: 1)));

    expect(leaps, 0);
    expect(sut.isDeviceLost, isFalse);
  });

  test('counts a device without a time zone as lost', () {
    device.hasTimeZone = false;

    expect(sut.isDeviceLost, isTrue);
  });

  test('is read in another time zone at once', () {
    sut.setTimeZone('EST5');

    expect(device.timeZone, 'EST5');
    expect(leaps, 1);
  });
}
