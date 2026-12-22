import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

(Library, FakeServer) newSut(Map<String, Object?> answers) {
  final server = FakeServer(answers);
  return (Library(client: server.client(), logger: MemoryLogger()), server);
}

Map<String, Object?> newPage(List<Map<String, Object?>> items, {int? total}) => {
  'Items': items,
  'TotalRecordCount': total ?? items.length,
};

void main() {
  const films = BaseItemDto({'Id': 'films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'});

  group('getViews', () {
    test('leaves out libraries this version cannot show', () async {
      final (sut, _) = newSut({
        'GET /UserViews': newPage([
          {'Id': 'a', 'CollectionType': 'movies'},
          {'Id': 'b', 'CollectionType': 'trailers'},
          {'Id': 'c'},
        ]),
      });

      expect((await sut.getViews()).map((view) => view.id), ['a', 'c']);
    });
  });

  group('getHome', () {
    test('keeps working shelves in order when one fails and one is empty', () async {
      final (sut, _) = newSut({
        'GET /UserItems/Resume': 500,
        'GET /Shows/NextUp': newPage([
          {'Id': 'e1'},
        ]),
        'GET /Items/Latest': [
          <String, Object?>{'Id': 'm1'},
        ],
      });

      expect((await sut.getHome([films])).map((shelf) => shelf.kind), [ShelfKind.nextUp, ShelfKind.latest]);
    });

    test('has no shelf of what is new on television', () async {
      final (sut, server) = newSut({
        'GET /UserItems/Resume': newPage(const []),
        'GET /Shows/NextUp': newPage(const []),
        'GET /Items/Latest': <Object>[],
      });

      await sut.getHome(const [
        films,
        BaseItemDto({'Id': 'tv', 'CollectionType': 'livetv'}),
      ]);

      expect(server.to('/Items/Latest').map((request) => request.uri.queryParameters['parentId']), ['films']);
    });

    test('fails when nothing could be loaded', () {
      final (sut, _) = newSut(const {
        'GET /UserItems/Resume': ServerUnreachable(''),
        'GET /Shows/NextUp': ServerUnreachable(''),
      });

      expect(sut.getHome(const []), throwsA(isA<ServerUnreachable>()));
    });
  });

  group('list', () {
    test('asks for films wherever they are inside a film library', () async {
      final (sut, server) = newSut({
        'GET /Items': newPage([
          {'Id': 'm1'},
        ]),
      });

      await sut
          .list(ItemQuery.inside(films).copyWith(sort: ItemSort.added, filters: {ItemFilter.isUnplayed}))
          .ensure(0);

      final query = server.requests.single.uri.queryParametersAll;
      expect(query['includeItemTypes'], ['Movie']);
      expect(query['recursive'], ['true']);
      expect(query['sortBy'], ['DateCreated', 'SortName']);
      expect(query['sortOrder'], ['Descending']);
      expect(query['filters'], ['IsUnplayed']);
      expect(query, isNot(contains('genreIds')));
    });

    test('shows a folder as it is, with its folders first', () async {
      final (sut, server) = newSut({'GET /Items': newPage(const [])});

      await sut.list(ItemQuery.inside(const BaseItemDto({'Id': 'f1', 'Type': 'Folder'}))).ensure(0);

      final query = server.requests.single.uri.queryParametersAll;
      expect(query['recursive'], ['false']);
      expect(query, isNot(contains('includeItemTypes')));
      expect(query['sortBy'], ['IsFolder', 'SortName']);
      expect(query['sortOrder'], ['Ascending', 'Ascending']);
    });

    for (final (letter, starts, before) in [('M', 'M', null), ('#', null, 'A')]) {
      test('finds names that start with $letter', () async {
        final (sut, server) = newSut({'GET /Items': newPage(const [])});

        await sut.list(ItemQuery.inside(films).copyWith(startsWith: () => letter)).ensure(0);

        final query = server.requests.single.uri.queryParameters;
        expect((query['nameStartsWith'], query['nameLessThan']), (starts, before));
      });
    }
  });

  group('ItemQuery.copyWith', () {
    const sut = ItemQuery(sort: ItemSort.added, order: SortOrder.ascending, startsWith: 'M');

    test('keeps what is not named', () {
      final copy = sut.copyWith(filters: {ItemFilter.isFavorite});

      expect((copy.sort, copy.order, copy.startsWith), (ItemSort.added, SortOrder.ascending, 'M'));
    });

    test('starts with the usual direction of another order, and can clear the letter', () {
      final copy = sut.copyWith(sort: ItemSort.name, startsWith: () => null);

      expect((copy.sort, copy.order, copy.startsWith), (ItemSort.name, null, null));
    });
  });

  group('getFollowing', () {
    const episode = BaseItemDto({'Id': 'e1', 'Type': 'Episode', 'SeriesId': 's1'});

    test('returns the later episodes, without the one itself', () async {
      final (sut, _) = newSut({
        'GET /Shows/s1/Episodes': newPage([
          {'Id': 'e1'},
          {'Id': 'e2'},
          {'Id': 'e3'},
        ]),
      });

      expect((await sut.getFollowing(episode)).map((item) => item.id), ['e2', 'e3']);
    });

    test('returns nothing after the last episode or a film', () async {
      final (sut, server) = newSut({
        'GET /Shows/s1/Episodes': newPage([
          {'Id': 'e1'},
        ]),
      });

      expect(await sut.getFollowing(episode), isEmpty);
      expect(await sut.getFollowing(const BaseItemDto({'Id': 'm1', 'Type': 'Movie'})), isEmpty);
      expect(server.requests, hasLength(1));
    });
  });

  test('getSeriesNextUp offers the first episode there is a file of when nothing is next', () async {
    final (sut, server) = newSut({
      'GET /Shows/NextUp': newPage(const []),
      'GET /Shows/s1/Episodes': newPage([
        {'Id': 'e1'},
      ]),
    });

    expect((await sut.getSeriesNextUp('s1'))?.id, 'e1');
    expect(server.to('/Shows/s1/Episodes').single.uri.queryParameters['isMissing'], 'false');
  });

  test('search does not ask the server about blank text', () async {
    final (sut, server) = newSut(const {});

    expect(await sut.search('  '), isEmpty);
    expect(server.requests, isEmpty);
  });

  test('search puts episodes after everything else', () async {
    final (sut, server) = newSut({
      'GET /Items': Sequence([
        newPage([
          {'Id': 'film'},
        ]),
        newPage([
          {'Id': 'episode'},
        ]),
      ]),
    });

    expect((await sut.search('ha')).map((item) => item.id), ['film', 'episode']);
    expect(server.requests.map((request) => request.uri.queryParametersAll['includeItemTypes']), [
      isNot(contains('Episode')),
      ['Episode'],
    ]);
  });

  test('setPlayed tells lists to reload', () async {
    final (sut, _) = newSut({
      'POST /UserPlayedItems/m1': {'Played': true},
    });

    await sut.setPlayed('m1', isPlayed: true);

    expect(sut.revision.value, 1);
  });

  group('PagedList', () {
    test('loads each page once, also when asked repeatedly', () async {
      final starts = <int>[];
      final sut = PagedList<int>(
        pageSize: 10,
        load: (start, limit) async {
          starts.add(start);
          return (items: [for (var i = start; i < start + limit; i++) i], total: 25);
        },
      );

      await Future.wait([sut.ensure(0), sut.ensure(5)]);
      await sut.ensure(3);
      await sut.ensure(24);
      await sut.ensure(25);

      expect(starts, [0, 20]);
      expect(sut[24], 24);
      expect(sut[12], isNull);
    });

    test('can load a page again after it failed', () async {
      var attempts = 0;
      final sut = PagedList<int>(
        pageSize: 10,
        load: (start, limit) async => ++attempts == 1 ? throw const ServerUnreachable('') : (items: [1], total: 1),
      );

      await sut.ensure(0);
      await sut.ensure(0);
      expect(sut.failure, isA<ServerUnreachable>());
      expect(attempts, 1);
      await sut.retry(0);

      expect(sut.failure, isNull);
      expect(sut[0], 1);
    });
  });

  group('ItemFacts', () {
    BaseItemDto newEpisode(Map<String, Object?> json) => BaseItemDto({'Type': 'Episode', ...json});

    test('writes episode codes', () {
      expect(newEpisode({'IndexNumber': 2, 'ParentIndexNumber': 1}).episodeCode, 'S1 E2');
      expect(newEpisode({'IndexNumber': 2, 'IndexNumberEnd': 3, 'ParentIndexNumber': 1}).episodeCode, 'S1 E2–3');
      expect(newEpisode({}).episodeCode, isNull);
      expect(const BaseItemDto({'Type': 'Movie', 'IndexNumber': 2}).episodeCode, isNull);
    });

    test('ignores a resume point in the first seconds', () {
      BaseItemDto watched(Duration position) => BaseItemDto({
        'RunTimeTicks': const Duration(minutes: 10).inTicks,
        'UserData': {'PlaybackPositionTicks': position.inTicks},
      });

      expect(watched(const Duration(seconds: 5)).progress, isNull);
      expect(watched(const Duration(minutes: 5)).progress, 0.5);
    });
  });

  group('ItemArtwork', () {
    test('borrows from the series for an episode without pictures', () {
      const episode = BaseItemDto({
        'Id': 'e1',
        'Type': 'Episode',
        'SeriesId': 's1',
        'SeriesPrimaryImageTag': 'p',
        'ParentBackdropItemId': 's1',
        'ParentBackdropImageTags': ['b'],
      });

      expect(episode.poster?.tag, 'p');
      expect(episode.wide?.tag, 'b');
      expect(episode.wide?.itemId, 's1');
    });

    test('is null when there is nothing to show', () {
      expect(const BaseItemDto({'Id': 'm1', 'Type': 'Movie', 'ImageTags': <String, Object?>{}}).poster, isNull);
    });
  });
}
