import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

BaseItemDto _set(String name) => BaseItemDto.of(id: name, type: BaseItemKind.boxSet, name: name);

void main() {
  late MemoryStore store;
  late HomeRows sut;

  HomeRows open({int slots = 3}) => HomeRows(preferences: PersonPreferences(store, 'u1'), slots: slots);

  /// The slots by number and the pinned rows by name.
  List<Object> order() => [
    for (final row in sut.all)
      switch (row) {
        HomeSlot(:final index) => index,
        PinnedRow(:final name) => name,
      },
  ];

  PinnedRow find(String name) => sut.all.whereType<PinnedRow>().singleWhere((row) => row.name == name);

  setUp(() {
    store = MemoryStore();
    sut = open();
  });

  test('HomeRows puts what is new below everything, and once', () {
    sut
      ..pin(_set('a'))
      ..pin(_set('b'))
      ..pin(_set('a'));

    expect(order(), [0, 1, 2, 'b', 'a']);
    expect(sut.has(_set('a')), isTrue);
  });

  test('HomeRows moves a row right under any other, and to the top', () {
    sut
      ..pin(_set('a'))
      ..pin(_set('b'));

    sut.move(find('b'), under: const HomeSlot(0));
    expect(order(), [0, 'b', 1, 2, 'a']);

    sut.move(find('a'), under: const HomeSlot(0));
    expect(order(), [0, 'a', 'b', 1, 2]);

    sut.move(find('a'), under: find('b'));
    expect(order(), [0, 'b', 'a', 1, 2]);

    sut.move(find('a'), under: null);
    expect(order(), ['a', 0, 'b', 1, 2]);
  });

  test('HomeRows are the same after a restart, also with fewer slots', () {
    sut
      ..pin(_set('a'))
      ..pin(_set('b'))
      ..move(find('b'), under: const HomeSlot(0));

    sut = open(slots: 2);

    expect(order(), [0, 'b', 1, 'a']);
    expect(find('b').type, BaseItemKind.boxSet);
  });

  test('HomeRows forget a row, and take a new name', () {
    sut
      ..pin(_set('a'))
      ..pin(_set('b'))
      ..remove('a')
      ..rename('b', 'Christmas');

    expect(order(), [0, 1, 2, 'Christmas']);
  });
}
