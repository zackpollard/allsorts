import 'package:client/components/highlight.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (name, index, from, to, expected) in [
    ('stays where nothing changed', 1, ['a', 'b'], ['a', 'b'], 1),
    ('goes along when something comes before it', 1, ['a', 'b'], ['x', 'a', 'b'], 2),
    ('stays in place when what it was on is gone', 1, ['a', 'b', 'c'], ['a', 'c'], 1),
    ('goes to the last one when the list got shorter', 2, ['a', 'b', 'c'], ['a'], 0),
    ('stays on the second of two with one name', 1, ['a', 'a'], ['a', 'a', 'b'], 1),
    ('starts over in an empty list', 1, ['a', 'b'], <String>[], 0),
  ]) {
    test(name, () => expect(followHighlight(index, from: from, to: to), expected));
  }
}
