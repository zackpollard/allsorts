import 'package:core/core.dart';
import 'package:test/test.dart';

List<NameGroup<String>> _cut(Iterable<String> names, {int limit = 3}) =>
    groupByName(names, nameOf: (name) => name, limit: limit);

void main() {
  group('groupByName', () {
    for (final (what, names, labels) in [
      ('nothing for an empty list', <String>[], <String>[]),
      ('one group for each letter', ['Abba', 'Air', 'Beck'], ['A', 'B']),
      ('accents and capitals beside their letter', ['eels', 'Élan', 'Enya'], ['E']),
      ('one group for all that is no letter', ['1 Mile', '10cc', '99', 'Abba'], ['#', 'A']),
      ('a full letter as it is', ['Sa', 'Sb', 'Sc'], ['S']),
      ('a letter that is too full in several', ['Sade', 'Santana', 'Seal', 'Sia', 'Sting'], ['Sa – Se', 'Si – St']),
      ('further in where that is not enough', ['Sam', 'San', 'Sao', 'Sap', 'Sun'], ['Sam – Sao', 'Sap – Su']),
      ('a name that ends early', ['S', 'S Club 7', 'Sade', 'Santana'], ['S', 'Sa']),
      ('the same name by number', ['Live', 'Live', 'Live', 'Live'], ['Live (1)', 'Live (2)']),
      ('signs by number', ['1', '2', '3', '4'], ['# (1)', '# (2)']),
      ('letters of other scripts together', ['Zaz', 'Аквариум', 'Би-2', 'Кино', 'Мумий'], ['Z', 'А – К', 'М']),
    ]) {
      test(what, () => expect([for (final group in _cut(names)) group.label], labels));
    }

    test('loses nothing and keeps to the limit in a long list', () {
      final names = [
        for (var i = 0; i < 5000; i++) '${'SSSTABCDE'[i % 9]}${String.fromCharCode(97 + i % 26)} ${i % 700}',
      ]..sort();

      final groups = _cut(names, limit: 200);

      expect([for (final group in groups) ...group.items], unorderedEquals(names));
      expect(groups.every((group) => group.items.length <= 200), isTrue);
      expect({for (final group in groups) (group.first, group.part)}, hasLength(groups.length));
      expect(groups.length, lessThan(60));
    });
  });

  group('findGroup', () {
    final groups = _cut(['1', 'Abba', 'Live', 'Live', 'Live', 'Live', 'Sade', 'Santana', 'Seal', 'Sia', 'Zaz']);

    for (final (what, first, part, label) in [
      ('finds the one that was named', 'si', 1, 'Si'),
      ('finds a numbered part', 'live', 2, 'Live (2)'),
      ('takes the last part when there are fewer by now', 'live', 5, 'Live (2)'),
      ('takes the one where such names are by now', 'sb', 1, 'Sa – Se'),
      ('takes the first for names before all others', '!', 1, '#'),
    ]) {
      test(what, () => expect(findGroup(groups, first, part: part).label, label));
    }
  });

  group('plainName', () {
    for (final (name, plain) in [
      ('Beyoncé', 'beyonce'),
      ('Beyonce\u0301', 'beyonce'),
      ('SIGUR RÓS', 'sigur ros'),
      ('Mötley Crüe', 'motley crue'),
      ('Łąki Łan', 'laki lan'),
      ('Straße', 'strasse'),
      ('Кино', 'кино'),
    ]) {
      test(name, () => expect(plainName(name), plain));
    }
  });

  group('spokenName', () {
    for (final (name, spoken) in [
      ("Guns N' Roses", 'guns n roses'),
      ('The Beatles', 'beatles'),
      ('The', 'the'),
      ('Simon & Garfunkel', 'simon and garfunkel'),
      ('AC/DC', 'ac dc'),
      ('P!nk ', 'p nk'),
      ('Би-2', 'би 2'),
    ]) {
      test(name, () => expect(spokenName(name), spoken));
    }
  });
}
