import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadStrings();
  });

  for (final (bits, expected) in [
    (720000, '720 kbps'),
    (2500000, '2.5 Mbps'),
    (18000000, '18 Mbps'),
    (593600000, '594 Mbps'),
  ]) {
    test('writes $expected', () => expect(formatBitrate(bits), expected));
  }

  for (final (day, age) in [(DateTime(2025, 6, 1), 39), (DateTime(2025, 6, 2), 40), (DateTime(2025, 11, 1), 40)]) {
    test('is $age on $day', () => expect(yearsBetween(DateTime(1985, 6, 2), day), age));
  }
}
