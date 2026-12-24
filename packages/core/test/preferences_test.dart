import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

enum _Fruit { apple, pear }

void main() {
  group('Setting', () {
    for (final (use, isAsking) in [(DeviceUse.shared, true), (DeviceUse.carried, false)]) {
      test(
        'who is watching is ${isAsking ? '' : 'not '}asked on a device that is ${use.name}, until told otherwise',
        () {
          final store = MemoryStore();
          expect(DevicePreferences(store, use: use).isAskingWho.value, isAsking);

          DevicePreferences(store, use: use).isAskingWho.value = !isAsking;

          expect(DevicePreferences(store, use: use).isAskingWho.value, !isAsking);
        },
      );
    }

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

    test('can be without a limit where there is one to begin with', () {
      final store = MemoryStore();
      Setting<int?> read() => Setting.limit(store, 'limit', initial: 3000000);
      expect(read().value, 3000000);

      read().value = null;
      expect(read().value, isNull);
      read().value = 3000000;

      expect(read().value, 3000000);
      expect(store.values, isEmpty);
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

  group('the tracks chosen for a series', () {
    const chosen = SeriesTracks(
      audio: TrackTraits(language: 'jpn', title: 'Japanese', codec: 'aac', place: 1),
    );

    test('survive a restart', () {
      final store = MemoryStore();
      PersonPreferences(store, 'p')
        ..rememberTracks('a', chosen)
        ..rememberTracks('b', const SeriesTracks(areSubtitlesOff: true));

      final sut = PersonPreferences(store, 'p');

      expect(sut.tracksOfSeries('a').toJson(), chosen.toJson());
      expect(sut.tracksOfSeries('b').areSubtitlesOff, isTrue);
      expect(sut.tracksOfSeries('c').toJson(), isEmpty);
    });

    test('are forgotten for the one that was left alone the longest', () {
      final sut = PersonPreferences(MemoryStore(), 'p')..rememberTracks('first', chosen);
      for (var number = 1; number < seriesMemoryLimit; number++) {
        sut.rememberTracks('$number', chosen);
      }
      sut
        ..rememberTracks('first', chosen)
        ..rememberTracks('new', chosen);

      expect(sut.tracksOfSeries('first').audio, isNotNull);
      expect(sut.tracksOfSeries('1').audio, isNull);
      expect(sut.tracksOfSeries('2').audio, isNotNull);
    });
  });
}
