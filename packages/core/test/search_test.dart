import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

final _now = DateTime.utc(2026, 6, 10, 20);

Map<String, Object?> _newPage(List<Map<String, Object?>> items) => {'Items': items, 'TotalRecordCount': items.length};

Map<String, Object?> _newView(String id, CollectionType? type) => {
  'Id': id,
  'Name': id,
  'Type': 'CollectionFolder',
  'CollectionType': ?type?.value,
};

Map<String, Object?> _newShowing(String id, String name, {required int start, int length = 60}) => {
  'Id': id,
  'Name': name,
  'Type': 'Program',
  'StartDate': _now.add(Duration(minutes: start)).toIso8601String(),
  'EndDate': _now.add(Duration(minutes: start + length)).toIso8601String(),
};

({Search sut, FakeServer server, MemoryLogger logger}) _newContext(
  Map<String, Object?> answers, {
  BaseItemDto? library,
  Shelf? Function(String term, List<Shelf> above)? beyond,
}) {
  final server = FakeServer(answers);
  final logger = MemoryLogger();
  final sut = Search(client: server.client(), logger: logger, now: () => _now, library: library, beyond: beyond);
  return (sut: sut, server: server, logger: logger);
}

List<String> _kindsOf(List<Shelf> rows) => [for (final row in rows) row.all!.kinds.map((kind) => kind.value).join('+')];

void main() {
  group('find', () {
    test('looks for what the libraries can hold, in a fixed order', () async {
      final ctx = _newContext({
        'GET /UserViews': _newPage([_newView('tv', CollectionType.tvshows), _newView('films', CollectionType.movies)]),
      });

      expect(_kindsOf(await ctx.sut.find('ha')), ['Movie', 'Series', 'Episode', 'Person', 'Studio']);
      expect(ctx.server.to('/UserViews').single.uri.queryParameters['includeHidden'], 'true');
    });

    test('shares one row between videos of both kinds', () async {
      final ctx = _newContext({
        'GET /UserViews': _newPage([
          _newView('home', CollectionType.homevideos),
          _newView('clips', CollectionType.musicvideos),
        ]),
      });

      expect(_kindsOf(await ctx.sut.find('ha')), contains('Video+MusicVideo'));
    });

    test('stays inside a library', () async {
      final ctx = _newContext({
        'GET /Items': _newPage(const []),
      }, library: BaseItemDto(_newView('films', CollectionType.movies)));

      final rows = await ctx.sut.find('ha');
      await rows.single.load();

      final query = ctx.server.requests.single.uri.queryParameters;
      expect((query['parentId'], query['includeItemTypes'], query['searchTerm']), ('films', 'Movie', 'ha'));
    });

    test('finds something else for the same words in one library than everywhere', () async {
      final server = FakeServer({
        'GET /UserViews': _newPage([_newView('films', CollectionType.movies)]),
        'GET /Items': (ApiRequest request) => _newPage([
          {'Id': request.uri.queryParameters['parentId'] ?? 'anywhere', 'Type': 'Movie'},
        ]),
        'GET /Persons': _newPage(const []),
        'GET /Studios': _newPage(const []),
      });
      Future<List<Shelf>> find(BaseItemDto? library) =>
          Search(client: server.client(), logger: MemoryLogger(), now: () => _now, library: library).find('ha');
      final shown = Shelves()..show(await find(const BaseItemDto({'Id': 'films', 'CollectionType': 'movies'})));
      await shown.answer;
      expect(shown.visible.value!.single.items.value!.single.id, 'films');

      shown.show(await find(null));
      await shown.answer;

      expect(shown.visible.value!.first.items.value!.single.id, 'anywhere');
    });

    test('looks for everything when nobody knows which libraries there are, and asks again', () async {
      final ctx = _newContext({'GET /UserViews': const ServerUnreachable('')});

      expect(await ctx.sut.find('ha'), hasLength(17));
      expect(ctx.logger.errors, hasLength(1));
      ctx.server.answers['GET /UserViews'] = _newPage([_newView('books', CollectionType.books)]);

      expect(_kindsOf(await ctx.sut.find('ha')), ['Person', 'Studio', 'AudioBook', 'Book']);
      await ctx.sut.find('har');
      expect(ctx.server.to('/UserViews'), hasLength(2));
    });

    test('shows the next showing of a programme, best matches first', () async {
      final ctx = _newContext({
        'GET /Items': _newPage([
          _newShowing('late', 'News', start: 300),
          _newShowing('over', 'News', start: -90),
          _newShowing('now', 'News', start: -10),
          _newShowing('other', 'News Quiz', start: -30),
          _newShowing('gone', 'Old News', start: -300),
        ]),
      }, library: BaseItemDto(_newView('tv', CollectionType.livetv)));

      final row = (await ctx.sut.find('news')).first;
      await row.load();

      expect(row.items.value!.map((programme) => programme.id), ['now', 'other']);
      expect(row.hasMore, isFalse);
    });
  });

  test('finds channels in Live TV, which older servers do not look for there', () async {
    final ctx = _newContext({
      'GET /Items': _newPage(const []),
    }, library: BaseItemDto(_newView('tv', CollectionType.livetv)));

    final rows = await ctx.sut.find('ha');
    await rows.last.load();

    final query = ctx.server.requests.single.uri.queryParameters;
    expect((query['includeItemTypes'], query['parentId']), ('LiveTvChannel', null));
    expect(rows.last.all!.parentId, isNull, reason: 'and neither does all of the row');
  });

  group('what the library does not have', () {
    final films = _newPage([_newView('films', CollectionType.movies)]);

    test('comes last, and knows what is above it', () async {
      late List<Shelf> known;
      final beyond = Shelf.of(const [], id: 'beyond', kind: ShelfKind.notInLibrary);
      final ctx = _newContext(
        {'GET /UserViews': films, 'GET /Items': _newPage(const [])},
        beyond: (term, above) {
          known = above;
          return term == 'ha' ? beyond : null;
        },
      );

      final rows = await ctx.sut.find('ha');
      expect(rows.last, same(beyond));
      expect(rows.take(rows.length - 1), known);
      expect(await ctx.sut.find('x'), isNot(contains(beyond)));
    });

    for (final (beyond, expected) in [
      (null, 'MediaSourceCount,Taglines'),
      ((String term, List<Shelf> above) => null, 'MediaSourceCount,Taglines,ProviderIds'),
    ]) {
      test('takes the numbers of titles: $expected', () async {
        final ctx = _newContext({'GET /UserViews': films, 'GET /Items': _newPage(const [])}, beyond: beyond);

        await (await ctx.sut.find('ha')).first.load();

        expect(ctx.server.to('/Items').single.uri.queryParametersAll['fields']!.join(','), expected);
      });
    }
  });

  group('getSuggestions', () {
    test('starts with favourites, and stays as it is when loaded again', () async {
      final ctx = _newContext({
        'GET /UserViews': _newPage([_newView('films', CollectionType.movies)]),
        'GET /Items': _newPage([
          {'Id': 'b', 'Type': 'Movie'},
          {'Id': 'a', 'Type': 'Movie'},
        ]),
      });
      final row = (await ctx.sut.getSuggestions()).single;

      await row.load();
      await row.load();

      final [first, second] = [for (final request in ctx.server.to('/Items')) request.uri.queryParametersAll];
      expect(first['includeItemTypes'], ['Movie']);
      expect(first['sortBy'], ['IsFavoriteOrLiked', 'Random']);
      expect(first['sortOrder'], ['Descending', 'Ascending']);
      expect(second['ids'], ['b', 'a']);
      expect(row.items.value!.map((item) => item.id), ['b', 'a']);
    });

    test('has nothing for a library of books', () async {
      final ctx = _newContext(const {}, library: BaseItemDto(_newView('books', CollectionType.books)));

      expect(await ctx.sut.getSuggestions(), isEmpty);
      expect(ctx.server.requests, isEmpty);
    });
  });

  test('remembers the last searches, each once', () {
    final sut = PersonPreferences(MemoryStore(), 'zed');

    for (var i = 0; i < 12; i++) {
      sut.rememberSearch('term $i');
    }
    sut.rememberSearch('term 5');

    expect(sut.searches.value.take(3), ['term 5', 'term 11', 'term 10']);
    expect(sut.searches.value, hasLength(10));
  });

  test('a list of what was found keeps its own order', () {
    expect(const ItemQuery(term: 'ha', kinds: [BaseItemKind.movie]).sorts, [ItemSort.name]);
  });
}
