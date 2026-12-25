import 'package:core/core.dart';
import 'package:test/test.dart';

void main() {
  for (final (name, letter) in [
    ('Amber Dream', 'A'),
    ('The Glass Harbour', 'G'),
    ('A Velvet Light', 'V'),
    ('An Hour', 'H'),
    ('A', 'A'),
    ('Theory of Tides', 'T'),
    ('Éclair', 'E'),
    ('...And Then', 'A'),
    ("'Tis the Season", 'T'),
    ('- The Return', 'R'),
    ('Ærø', 'A'),
    ('1987', '#'),
    ('(Unfinished)', '#'),
    ('Война', '#'),
    ('', '#'),
  ]) {
    test('"$name" is under $letter', () => expect(letterOf(name), letter));
  }
}
