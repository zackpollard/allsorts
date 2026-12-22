import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  for (final (code, short) in [
    ('ger', 'de'),
    ('deu', 'de'),
    ('de-AT', 'de'),
    ('EN', 'en'),
    ('nor', 'nb'),
    ('tlh', 'tlh'),
    ('und', null),
    ('', null),
    (null, null),
  ]) {
    test('$code is $short', () => expect(shortLanguage(code), short));
  }
}
