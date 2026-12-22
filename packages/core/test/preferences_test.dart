import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

enum _Fruit { apple, pear }

void main() {
  group('Setting', () {
    test('survives a restart', () {
      final store = MemoryStore();
      Setting.limit(store, 'limit').value = 8000000;
      Setting.flag(store, 'flag', initial: true).value = false;
      Setting.choice(store, 'fruit', _Fruit.values, initial: _Fruit.apple).value = _Fruit.pear;
      Setting.number(store, 'number', initial: 5).value = 0;
      Setting.text(store, 'text').value = 'hevc';

      expect(Setting.limit(store, 'limit').value, 8000000);
      expect(Setting.flag(store, 'flag', initial: true).value, isFalse);
      expect(Setting.choice(store, 'fruit', _Fruit.values, initial: _Fruit.apple).value, _Fruit.pear);
      expect(Setting.number(store, 'number', initial: 5).value, 0);
      expect(Setting.text(store, 'text').value, 'hevc');
    });

    test('starts as it should when what is stored makes no sense', () {
      final store = MemoryStore({'limit': 'nonsense', 'fruit': 'stone'});

      expect(Setting.limit(store, 'limit').value, isNull);
      expect(Setting.choice(store, 'fruit', _Fruit.values, initial: _Fruit.pear).value, _Fruit.pear);
    });

    test('stores nothing for the initial value, so that a better default can follow later', () {
      final store = MemoryStore();
      Setting.flag(store, 'flag', initial: true)
        ..value = false
        ..value = true;

      expect(store.values, isEmpty);
    });
  });

  test('PersonPreferences are separate for each person', () {
    final store = MemoryStore();
    PersonPreferences(store, 's1/u1').isCinemaModeOn.value = false;

    expect(PersonPreferences(store, 's1/u1').isCinemaModeOn.value, isFalse);
    expect(PersonPreferences(store, 's1/u2').isCinemaModeOn.value, isTrue);
  });
}
