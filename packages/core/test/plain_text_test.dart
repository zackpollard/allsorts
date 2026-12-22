import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  for (final (formatted, expected) in [
    ('Nothing special', 'Nothing special'),
    ('**Welcome** to the *test* server', 'Welcome to the test server'),
    ('Ask [Sam](https://example.com) or ![logo](x.png)', 'Ask Sam or logo'),
    ('# Hello\n> Quiet\nplease', 'Hello\nQuiet\nplease'),
    ('<p>One</p><b>Two</b><br/>Three', 'One\nTwo\nThree'),
    ('2 * 3 * 4 and a_file_name stay', '2 * 3 * 4 and a_file_name stay'),
  ]) {
    test('reads "${formatted.replaceAll('\n', ' ')}"', () {
      expect(plainText(formatted), expected);
    });
  }
}
