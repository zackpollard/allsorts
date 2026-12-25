import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  for (final (count, sizes) in [
    (0, <int>[]),
    (2, [2]),
    (3, [3]),
    (7, [3, 3, 1]),
  ]) {
    test('$count things in portions of three', () {
      final all = [for (var i = 0; i < count; i++) i];

      final portions = portionsOf(all, 3);

      expect(portions.map((portion) => portion.length), sizes);
      expect(portions.expand((portion) => portion), all);
    });
  }
}
