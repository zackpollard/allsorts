import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  group('hasWords', () {
    for (final (typed, isThere) in [
      ('wi-fi', true),
      ('WIFI', true),
      ('qual', true),
      ('home  quality ', true),
      ('playback home', true),
      ('', true),
      ('ality', false),
      ('quality film', false),
    ]) {
      test('"$typed" is ${isThere ? '' : 'not '}there', () {
        expect(hasWords(['Quality at home (Wi-Fi)', 'Playback'], typed), isThere);
      });
    }

    test('knows letters of every kind', () {
      expect(hasWords(['Größe der Schrift'], 'grö'), isTrue);
      expect(hasWords(["Who's watching?"], 'whos'), isTrue);
    });
  });
}
