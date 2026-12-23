import 'package:core/core.dart';
import 'package:test/test.dart';

const _short = Duration(milliseconds: 20);
const _long = Duration(hours: 1);

Future<void> _wait() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  test('nothing happens while it may not rest, however long nobody is there', () async {
    var canRest = false;
    final sut = IdleWatch(limit: () => _short, canRest: () => canRest)
      ..protect(_short)
      ..touch();
    await _wait();
    expect(sut.isIdle.value, isFalse);

    canRest = true;
    sut.touch();
    await _wait();

    expect(sut.isIdle.value, isTrue);
    sut.stop();
  });

  group('leaveTime', () {
    test('waits longer than usual, but not for ever', () async {
      final sut = IdleWatch(limit: () => _short)
        ..leaveTime(_short * 20)
        ..touch();
      await _wait();
      expect(sut.isIdle.value, isFalse);

      await Future<void>.delayed(_short * 20);

      expect(sut.isIdle.value, isTrue);
      sut.stop();
    });

    test('counts from the last key, whatever comes and goes meanwhile', () async {
      final sut = IdleWatch(limit: () => _short)..touch();

      for (var i = 0; i < 20; i++) {
        final end = sut.leaveTime(_short * 10);
        await Future<void>.delayed(_short);
        end();
      }

      expect(sut.isIdle.value, isTrue);
      sut.leaveTime(_long);
      await _wait();
      expect(sut.isIdle.value, isTrue);
      sut.stop();
    });

    test('never makes the wait shorter', () async {
      final sut = IdleWatch(limit: () => _long)
        ..leaveTime(_short)
        ..touch();

      await _wait();

      expect(sut.isIdle.value, isFalse);
      sut.stop();
    });

    test('ends when it is over', () async {
      final sut = IdleWatch(limit: () => _short);

      sut.leaveTime(_long)();
      sut.touch();
      await _wait();

      expect(sut.isIdle.value, isTrue);
      sut.stop();
    });

    test('changes nothing for those who want no screensaver', () async {
      final sut = IdleWatch(limit: () => null)
        ..leaveTime(_short)
        ..touch();

      await _wait();

      expect(sut.isIdle.value, isFalse);
      sut.stop();
    });

    test('does not hold back what protects the screen', () async {
      final sut = IdleWatch(limit: () => _short)
        ..leaveTime(_long)
        ..protect(_short);

      await _wait();

      expect(sut.isIdle.value, isTrue);
      sut.stop();
    });
  });

  group('protect', () {
    for (final (name, limit) in [('nobody wants a screensaver', null), ('it would come late', _long)]) {
      test('rests also when $name', () async {
        final sut = IdleWatch(limit: () => limit);

        sut.protect(_short);
        await _wait();

        expect(sut.isIdle.value, isTrue);
        sut.stop();
      });
    }

    test('ends when it is over, and only once', () async {
      final sut = IdleWatch(limit: () => null);
      final end = sut.protect(_short);

      end();
      sut.protect(_long);
      end();
      sut.touch();
      await _wait();

      expect(sut.isIdle.value, isFalse);
      sut.stop();
    });

    test('waits for a video like everything else', () async {
      final sut = IdleWatch(limit: () => null)..protect(_short);
      final end = sut.stayAwake();
      await _wait();
      expect(sut.isIdle.value, isFalse);

      end();
      await _wait();

      expect(sut.isIdle.value, isTrue);
      sut.stop();
    });
  });
}
