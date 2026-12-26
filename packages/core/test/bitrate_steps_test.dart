import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  group('the steps', () {
    test('go from the least to the most, and then to no limit', () {
      expect(bitrateSteps.first, leastBitrate);
      expect(bitrateSteps[bitrateSteps.length - 2], mostBitrate);
      expect(bitrateSteps.last, isNull);
      final numbers = bitrateSteps.nonNulls.toList();
      expect(numbers, [...numbers.toSet()]..sort());
    });

    test('are smaller where there is little', () {
      final numbers = bitrateSteps.nonNulls.toList();
      expect(numbers.take(9), [for (var tenths = 3; tenths <= 10; tenths++) tenths * 100000, 1200000]);
      expect(numbers.where((step) => step > 100000000), [105000000, 110000000, 115000000, 120000000]);
    });
  });

  group('a step', () {
    for (final (name, from, by, to) in [
      ('goes on', 4000000, 1, 4500000),
      ('goes back', 4000000, -1, 3800000),
      ('goes several at once', 1000000, 3, 1600000),
      ('goes on from a number between two', 4300000, 1, 4500000),
      ('goes back from a number between two', 4300000, -1, 4000000),
      ('ends at the least', 400000, -5, 300000),
      ('goes from the most to no limit', 120000000, 1, null),
      ('stays at no limit', null, 1, null),
      ('comes back from no limit', null, -1, 120000000),
    ]) {
      test(name, () => expect(stepBitrate(from, by: by), to));
    }
  });

  group('a number that was typed', () {
    for (final (typed, bitrate) in [
      ('4', 4000000),
      ('4.', 4000000),
      ('4.5', 4500000),
      ('0.3', 300000),
      ('120', 120000000),
      ('0.2', null),
      ('120.1', null),
      ('', null),
      ('.', null),
    ]) {
      test('"$typed" is ${bitrate ?? 'none'}', () => expect(readBitrate(typed), bitrate));
    }
  });

  group('somebody who never put a quality together begins', () {
    for (final (name, current, file, most) in [
      ('with the limit they have', const Quality.upTo(3000000), 20000000, 3000000),
      ('with less than a small file has', Quality.best, 5000000, 4000000),
      ('with a usual number for a large file', Quality.automatic, 60000000, usualCustomBitrate),
      ('with a usual number where there is no file', Quality.best, null, usualCustomBitrate),
      ('with the least for a file that has hardly anything', Quality.best, 200000, leastBitrate),
    ]) {
      test(name, () => expect(beginCustom(current: current, fileBitrate: file), CustomQuality(most: most)));
    }
  });
}
