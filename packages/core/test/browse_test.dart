import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

Map<String, Object?> newPage(List<Map<String, Object?>> items) => {'Items': items, 'TotalRecordCount': items.length};

void main() {
  const films = BaseItemDto({'Id': 'films', 'CollectionType': 'movies'});
  const series = BaseItemDto({'Id': 'series', 'CollectionType': 'tvshows'});
  const mixed = BaseItemDto({'Id': 'mixed'});
  const playlists = BaseItemDto({'Id': 'playlists', 'CollectionType': 'playlists'});
  const books = BaseItemDto({'Id': 'books', 'CollectionType': 'books'});

  (Browse, FakeServer) newSut(Map<String, Object?> answers) {
    final server = FakeServer(answers);
    return (Browse(client: server.client(), logger: MemoryLogger()), server);
  }

  group('getFavorites', () {
    test('asks for each kind apart, films in collections included', () async {
      final (sut, server) = newSut({'GET /Items': newPage(const [])});

      final shelves = sut.getFavorites();
      await shelves.first.load();

      final query = server.requests.single.uri.queryParameters;
      expect(
        (query['includeItemTypes'], query['filters'], query['collapseBoxSetItems']),
        ('Movie', 'IsFavorite', 'false'),
      );
      expect(shelves.map((shelf) => shelf.id), containsAll(['Series', 'Person', 'Studio', 'LiveTvChannel', 'Photo']));
    });
  });

  group('getSuggestions', () {
    test('names the film each recommendation comes from', () async {
      final (sut, _) = newSut({
        'GET /Movies/Recommendations': [
          {
            'RecommendationType': 'SimilarToRecentlyPlayed',
            'BaselineItemName': 'Glass Forest',
            'CategoryId': 'same',
            'Items': [
              {'Id': '1'},
            ],
          },
          {
            'RecommendationType': 'HasLikedDirector',
            'BaselineItemName': 'Ada Berg',
            'CategoryId': 'same',
            'Items': [
              {'Id': '2'},
            ],
          },
        ],
      });

      final shelves = await sut.getSuggestions(films);

      expect(shelves.map((shelf) => (shelf.kind, shelf.name)), [
        (ShelfKind.continueWatching, null),
        (ShelfKind.latest, null),
        (ShelfKind.becauseWatched, 'Glass Forest'),
        (ShelfKind.directedBy, 'Ada Berg'),
      ]);
      expect(shelves.map((shelf) => shelf.id).toSet(), hasLength(4));
    });

    test('shows what was marked among the recommendations, in the same place', () async {
      final (sut, server) = newSut({
        'GET /Movies/Recommendations': [
          {
            'Items': [
              {'Id': '1'},
              {'Id': '2'},
            ],
          },
        ],
        'GET /Items': newPage(const [
          {
            'Id': '2',
            'UserData': {'Played': true},
          },
          {'Id': '1'},
        ]),
      });
      final shelf = (await sut.getSuggestions(films)).last;
      await shelf.ensure();

      await shelf.refresh(const LibraryChange.marked({'3'}));
      expect(server.to('/Items'), isEmpty);
      await shelf.refresh(const LibraryChange.marked({'2'}));

      expect(shelf.items.value!.map((item) => (item.id, item.isPlayed)), [('1', false), ('2', true)]);
      expect(server.to('/Movies/Recommendations'), hasLength(1));
    });

    test('does without recommendations when the server has none to give', () async {
      final (sut, _) = newSut({'GET /Movies/Recommendations': 500});

      expect(await sut.getSuggestions(films), hasLength(2));
    });

    for (final (view, kinds) in [
      (series, [ShelfKind.continueWatching, ShelfKind.nextUp, ShelfKind.latest]),
      (mixed, [ShelfKind.continueWatching, ShelfKind.nextUp, ShelfKind.latest]),
      (
        const BaseItemDto({'Id': 'clips', 'CollectionType': 'musicvideos'}),
        [ShelfKind.latest, ShelfKind.playedOften, ShelfKind.playedLast],
      ),
      (books, [ShelfKind.continueReading, ShelfKind.continueListening, ShelfKind.latest]),
    ]) {
      test('has ${kinds.map((kind) => kind.name)} for ${view.id}', () async {
        final (sut, _) = newSut(const {});

        expect((await sut.getSuggestions(view)).map((shelf) => shelf.kind), kinds);
      });
    }

    test('has series like those watched last', () async {
      final (sut, _) = newSut({
        'GET /Items': newPage(const [
          {'Id': 'e1', 'SeriesId': 'harbour', 'SeriesName': 'Harbour'},
        ]),
        'GET /Items/harbour/Similar': newPage(const [
          {'Id': 'a'},
          {'Id': 'b'},
          {'Id': 'c'},
        ]),
      });

      final shelf = (await sut.getSuggestions(series)).last;
      await shelf.load();

      expect((shelf.kind, shelf.name), (ShelfKind.becauseWatched, 'Harbour'));
      expect(shelf.items.value, hasLength(3));
    });

    test('tells books that are read from books that are heard', () async {
      final (sut, server) = newSut({'GET /UserItems/Resume': newPage(const [])});

      for (final shelf in (await sut.getSuggestions(books)).take(2)) {
        await shelf.load();
      }

      expect(server.requests.map((request) => request.uri.queryParameters['mediaTypes']), ['Book', 'Audio']);
    });

    test('stays inside its library', () async {
      final (sut, server) = newSut({
        'GET /UserItems/Resume': newPage(const []),
        'GET /Shows/NextUp': newPage(const []),
        'GET /Items/Latest': <Object>[],
        'GET /Items': newPage(const []),
      });

      for (final shelf in await sut.getSuggestions(series)) {
        await shelf.load();
      }

      expect(server.requests, hasLength(4));
      expect(server.requests.map((request) => request.uri.queryParameters['parentId']).toSet(), {'series'});
    });
  });

  group('getGenres', () {
    test('has a row for each, with the same films when it loads again', () async {
      final (sut, server) = newSut({
        'GET /Genres': newPage([
          {'Id': 'drama', 'Name': 'Drama'},
        ]),
        'GET /Items': Sequence([
          newPage([
            {'Id': 'b'},
            {'Id': 'gone'},
            {'Id': 'a'},
          ]),
          newPage([
            {'Id': 'a'},
            {'Id': 'b'},
          ]),
        ]),
      });

      final shelf = (await sut.getGenres(films)).single;
      await shelf.load();
      await shelf.load();

      expect((shelf.name, shelf.isLazy), ('Drama', true));
      expect(shelf.items.value?.map((item) => item.id), ['b', 'a']);
      final [first, second] = server.to('/Items').map((request) => request.uri.queryParametersAll).toList();
      expect(
        [first['sortBy'], first['genreIds'], first['parentId']],
        [
          ['Random'],
          ['drama'],
          ['films'],
        ],
      );
      expect(second['ids'], ['b', 'gone', 'a']);
    });
  });

  group('getUpcoming', () {
    test('has a row for each day, the last one included, and leaves out episodes without a date', () async {
      final (sut, _) = newSut({
        'GET /Shows/Upcoming': newPage([
          {'Id': '1', 'PremiereDate': '2026-12-22T00:00:00.0000000Z'},
          {'Id': '2', 'PremiereDate': '2026-12-22T00:00:00.0000000Z'},
          {'Id': '3'},
          {'Id': '4', 'PremiereDate': '2026-12-24T00:00:00.0000000Z'},
        ]),
      });

      final shelves = await sut.getUpcoming(series);
      await Future.wait([for (final shelf in shelves) shelf.ensure()]);

      expect(shelves.map((shelf) => (shelf.day, shelf.items.value!.length)), [
        (DateTime(2026, 12, 22), 2),
        (DateTime(2026, 12, 24), 1),
      ]);
    });
  });

  group('LibrarySection', () {
    test('starts with everything in a library', () {
      expect(LibrarySection.of(films).first, LibrarySection.films);
      expect(LibrarySection.of(series).first, LibrarySection.series);
      expect(LibrarySection.of(mixed).first, LibrarySection.folders);
    });

    for (final (section, view, kinds, isRecursive) in [
      (LibrarySection.films, films, [BaseItemKind.movie], true),
      (LibrarySection.episodes, series, [BaseItemKind.episode], true),
      (LibrarySection.mixed, mixed, [BaseItemKind.movie, BaseItemKind.series], true),
      (LibrarySection.folders, mixed, <BaseItemKind>[], false),
      (LibrarySection.collections, films, [BaseItemKind.boxSet], true),
      (LibrarySection.favorites, playlists, [BaseItemKind.playlist], true),
      (LibrarySection.books, books, [BaseItemKind.book, BaseItemKind.audioBook], true),
      (LibrarySection.favorites, books, [BaseItemKind.book, BaseItemKind.audioBook], true),
      (LibrarySection.folders, books, <BaseItemKind>[], false),
    ]) {
      test('${section.name} of ${view.id} lists $kinds', () {
        final query = section.queryFor(view)!;

        expect([query.parentId, query.kinds, query.isRecursive], [view.id, kinds, isRecursive]);
      });
    }

    test('studios are those with something of the library in them', () {
      final query = LibrarySection.studios.queryFor(series)!;

      expect(query.listedApart, BaseItemKind.studio);
      expect(query.containing, [BaseItemKind.series]);
    });

    test('authors are those who wrote something in the library', () async {
      final server = FakeServer({'GET /Persons': newPage(const [])});
      final library = Library(client: server.client(), logger: MemoryLogger());

      await library.list(LibrarySection.authors.queryFor(books)!).ensure(0);

      final query = server.requests.single.uri.queryParameters;
      expect((query['parentId'], query['personTypes']), ('books', 'Author'));
    });

    test('has no list for those that show rows', () {
      expect(LibrarySection.suggestions.queryFor(films), isNull);
      expect(LibrarySection.genres.queryFor(films), isNull);
    });

    test('keeps choices under the names of the official apps', () {
      expect(LibrarySection.films.settingsNameFor(films), 'films-movies');
      expect(LibrarySection.collections.settingsNameFor(films), 'films-moviecollections');
      expect(LibrarySection.startSettingFor(films), 'landing-films');
    });
  });
}
