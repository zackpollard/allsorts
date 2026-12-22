import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

Map<String, Object?> _newPage(List<Map<String, Object?>> items) => {'Items': items, 'TotalRecordCount': items.length};

List<Map<String, Object?>> _titles(String ids) => [
  for (final id in ids.split('')) {'Id': id},
];

Map<String, Object?> _newEpisode(String series) => {
  'Id': 'episode of $series',
  'SeriesId': series,
  'SeriesName': series,
};

Suggestion _newIdea(List<Map<String, Object?>> items) =>
    Suggestion(ShelfKind.becauseWatched, items: [for (final item in items) BaseItemDto(item)]);

List<String> _ids(Suggestion suggestion) => [for (final item in suggestion.items) item.id!];

void main() {
  group('siftSuggestions', () {
    for (final (what, seen) in [
      ('was watched', const {'Played': true}),
      ('was started', const {'PlaybackPositionTicks': 1}),
    ]) {
      test('leaves out what $what', () {
        final idea = _newIdea([
          {'Id': 'seen', 'UserData': seen},
          ..._titles('abc'),
        ]);

        expect(_ids(siftSuggestions([idea]).single), ['a', 'b', 'c']);
      });
    }

    test('has every title once, and none that is known', () {
      final sifted = siftSuggestions([_newIdea(_titles('abcx')), _newIdea(_titles('adebf'))], known: {'x'});

      expect(sifted.map(_ids), [
        ['a', 'b', 'c'],
        ['d', 'e', 'f'],
      ]);
    });

    test('drops a row that is short, and leaves its titles to the next', () {
      final sifted = siftSuggestions([_newIdea(_titles('ab')), _newIdea(_titles('abc'))]);

      expect(_ids(sifted.single), ['a', 'b', 'c']);
    });
  });

  group('getSeries', () {
    test('asks for what is like the last three, without any that were started', () async {
      final server = FakeServer({
        'GET /Items': _newPage([for (final series in _titles('pqrs')) _newEpisode(series['Id']! as String)]),
        for (final (index, series) in ['p', 'q', 'r'].indexed)
          'GET /Items/$series/Similar': _newPage(_titles(['sabc', 'defg', 'hijk'][index])),
      });

      final suggestions = await Suggestions(server.client()).getSeries(const ['series']);

      expect(suggestions.map((idea) => (idea.name, _ids(idea).join())), [('p', 'abc'), ('q', 'defg'), ('r', 'hijk')]);
      expect(server.to('/Items/s/Similar'), isEmpty);
    });

    test('takes the last ones of each library in turns', () async {
      final server = FakeServer({
        'GET /Items': (ApiRequest request) => _newPage([
          for (final series in _titles(request.uri.queryParameters['parentId']!)) _newEpisode(series['Id']! as String),
        ]),
        for (final series in ['p', 'q', 'x']) 'GET /Items/$series/Similar': _newPage(const []),
      });

      await Suggestions(server.client()).getSeries(const ['pqr', 'xyz']);

      expect(server.requests.map((request) => request.uri.path).where((path) => path.endsWith('Similar')), [
        '/Items/p/Similar',
        '/Items/x/Similar',
        '/Items/q/Similar',
      ]);
    });

    test('leaves out what is in a library that is left out', () async {
      final server = FakeServer({
        'GET /Items': (ApiRequest request) =>
            _newPage(request.uri.queryParameters['parentId'] == 'kids' ? _titles('ab') : [_newEpisode('p')]),
        'GET /Items/p/Similar': _newPage(_titles('abcde')),
      });

      final suggestions = await Suggestions(server.client()).getSeries(const ['series'], leftOut: const ['kids']);

      expect(_ids(suggestions.single), ['c', 'd', 'e']);
    });
  });

  group('getForHome', () {
    final films = {'Id': 'films', 'CollectionType': 'movies'};
    final series = {'Id': 'series', 'CollectionType': 'tvshows'};

    test('has films and series in turns, four rows at most', () async {
      final server = FakeServer({
        'GET /UserViews': _newPage([
          {'Id': 'music', 'CollectionType': 'music'},
          films,
          series,
        ]),
        'GET /Movies/Recommendations': [
          for (final titles in ['abc', 'def', 'ghi']) {'BaselineItemName': titles, 'Items': _titles(titles)},
        ],
        'GET /Items': _newPage([_newEpisode('p'), _newEpisode('q')]),
        'GET /Items/p/Similar': _newPage(_titles('123')),
        'GET /Items/q/Similar': _newPage(_titles('456')),
      });

      final suggestions = await Suggestions(server.client()).getForHome();

      expect(suggestions.map((idea) => idea.name), ['abc', 'p', 'def', 'q']);
      expect(server.to('/Movies/Recommendations').single.uri.queryParameters['parentId'], 'films');
      expect(server.to('/Items').single.uri.queryParameters['parentId'], 'series');
    });

    test('looks for both in a library without a type', () async {
      final server = FakeServer({
        'GET /UserViews': _newPage([
          {'Id': 'mixed'},
        ]),
        'GET /Movies/Recommendations': const <Object>[],
        'GET /Items': _newPage(const []),
      });

      await Suggestions(server.client()).getForHome();

      expect(server.to('/Movies/Recommendations'), hasLength(1));
      expect(server.to('/Items'), hasLength(1));
    });

    test('takes out what is in libraries that are left out, and asks nothing about one that is gone', () async {
      final server = FakeServer({
        'GET /UserViews': _newPage([
          films,
          series,
          {'Id': 'kids', 'CollectionType': 'tvshows'},
        ]),
        'GET /Items': (ApiRequest request) =>
            _newPage(request.uri.queryParameters['parentId'] == 'kids' ? _titles('ab') : [_newEpisode('p')]),
        'GET /Items/p/Similar': _newPage(_titles('abcde')),
      });

      final suggestions = await Suggestions(server.client()).getForHome(leftOut: const {'films', 'kids', 'gone'});

      expect(_ids(suggestions.single), ['c', 'd', 'e']);
      expect(server.to('/UserViews').single.uri.queryParameters['includeHidden'], 'true');
      expect(server.to('/Items').map((request) => request.uri.queryParameters['parentId']), ['series', 'kids']);
    });
  });
}
