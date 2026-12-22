import 'package:core/core.dart';
import 'package:test/test.dart';

const _short = Duration(milliseconds: 20);
const _long = Duration(hours: 1);

Future<void> _wait() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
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
