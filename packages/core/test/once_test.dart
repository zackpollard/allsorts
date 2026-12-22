import 'package:core/src/once.dart';
import 'package:test/test.dart';

void main() {
  group('Once', () {
    test('gives everyone the answer to one question', () async {
      var asked = 0;
      final sut = Once(() async => ++asked);

      expect(await Future.wait([sut.get(), sut.get()]), [1, 1]);
      expect(await sut.get(), 1);
    });

    test('asks again after a failure', () async {
      var asked = 0;
      final sut = Once(() async => ++asked == 1 ? throw const FormatException() : asked);

      await expectLater(sut.get(), throwsFormatException);

      expect(await sut.get(), 2);
    });
  });
}
