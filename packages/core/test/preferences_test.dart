import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  test('Preferences survive a restart', () {
    final store = MemoryStore();
    Preferences(store)
      ..maxBitrate.value = 8000000
      ..isAutoplayOn.value = false;

    final sut = Preferences(store);

    expect(sut.maxBitrate.value, 8000000);
    expect(sut.isAutoplayOn.value, isFalse);
  });

  test('Preferences start with the best quality and autoplay', () {
    final sut = Preferences(MemoryStore({'max_bitrate': 'nonsense'}));

    expect(sut.maxBitrate.value, isNull);
    expect(sut.isAutoplayOn.value, isTrue);
  });
}
