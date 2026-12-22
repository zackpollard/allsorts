import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  const films = BaseItemDto({'Id': 'films', 'CollectionType': 'movies'});
  const music = BaseItemDto({'Id': 'music', 'CollectionType': 'music'});

  /// A hundred names, of which three start with a number, forty come before M and ten start with it.
  Object? newCount(ApiRequest request) => {
    'Items': const <Object>[],
    'TotalRecordCount': switch (request.uri.queryParameters) {
      {'nameLessThan': 'A'} => 3,
      {'nameLessThan': 'M'} => 40,
      {'nameStartsWith': 'M'} => 10,
      _ => 100,
    },
  };

  for (final (letter, order, place) in [
    ('M', SortOrder.ascending, 40),
    ('#', SortOrder.ascending, 0),
    ('M', SortOrder.descending, 50),
    ('#', SortOrder.descending, 97),
  ]) {
    test('finds $letter in ${order.value.toLowerCase()} order', () async {
      final server = FakeServer({'GET /Items': newCount});
      final sut = Library(client: server.client(), logger: MemoryLogger());
      final query = ItemQuery.inside(films).copyWith(
        order: order,
        choices: const FilterChoices({
          FilterGroup.genres: {'Drama'},
        }),
      );

      expect(await sut.findLetter(query, letter), place);
      expect(server.requests.map((request) => request.uri.queryParameters['genres']), everyElement('Drama'));
    });
  }

  for (final (what, query, isPlace) in [
    ('films by name', ItemQuery.inside(films), true),
    ('films by rating', ItemQuery.inside(films).copyWith(sort: ItemSort.rating), false),
    ('people', const ItemQuery(kinds: [BaseItemKind.person]), true),
    // Folders come before other things, so each letter is there twice.
    ('a folder', ItemQuery.inside(music), false),
  ]) {
    test('a letter ${isPlace ? 'is a place' : 'has no place'} in $what', () {
      expect(query.isInNameOrder, isPlace);
    });
  }
}
