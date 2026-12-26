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

  group('count', () {
    for (final (type, kinds) in [
      ('movies', 'Movie'),
      ('tvshows', 'Series'),
      ('music', 'MusicAlbum'),
      ('homevideos', 'Photo,Video'),
    ]) {
      test('asks how much there is in $type, and for nearly nothing of it', () async {
        final (sut, server) = newSut({'GET /Items': newPage(const [], total: 1412)});

        expect(await sut.count(BaseItemDto({'Id': 'view', 'CollectionType': type})), 1412);

        final asked = server.requests.single.uri.queryParameters;
        expect(asked['parentId'], 'view');
        expect(server.requests.single.uri.queryParametersAll['includeItemTypes']!.join(','), kinds);
        expect(asked['limit'], '1');
      });
    }

    for (final type in ['livetv', null]) {
      test('asks for nothing where a number says nothing: ${type ?? 'a mix of all kinds'}', () async {
        final (sut, server) = newSut(const {});

        expect(await sut.count(BaseItemDto({'Id': 'view', 'CollectionType': type})), isNull);
        expect(server.requests, isEmpty);
      });
    }
  });

  test('finds a video with its files, where there is one', () async {
    final (sut, server) = newSut({
      'GET /Items': newPage([
        {'Id': 'film'},
      ]),
      'GET /Items/film': {
        'Id': 'film',
        'MediaSources': const [<String, Object?>{}],
      },
    });
    expect((await sut.findVideo())?.mediaSources, hasLength(1));
    expect(server.requests.first.uri.queryParametersAll['limit'], ['1']);

    final (empty, _) = newSut({'GET /Items': newPage([])});
    expect(await empty.findVideo(), isNull);
  });

  group('getSurprise', () {
    const query = ItemQuery(parentId: 'films', kinds: [BaseItemKind.movie], sort: ItemSort.rating);

    /// A library with these titles, seen or not. Picks the first ones that fit.
    (Library, FakeServer) newLibrary({List<String> unseen = const [], List<String> seen = const []}) => newSut({
      'GET /Items': (ApiRequest request) {
        final titles = request.uri.queryParameters['filters'] == 'IsPlayed' ? seen : unseen;
        return newPage([
          for (final id in titles.take(int.parse(request.uri.queryParameters['limit']!))) {'Id': id},
        ]);
      },
    });

    test('picks at random from what has not been seen', () async {
      final (sut, server) = newLibrary(unseen: ['new'], seen: ['old']);

      expect((await sut.getSurprise(query))?.id, 'new');

      final asked = server.requests.single.uri.queryParametersAll;
      expect(asked['parentId'], ['films']);
      expect(asked['includeItemTypes'], ['Movie']);
      expect(asked['sortBy'], ['Random']);
    });

    test('picks another one each time, also when that means one that was seen', () async {
      final (sut, _) = newLibrary(unseen: ['new'], seen: ['old', 'older']);

      final picks = [for (var i = 0; i < 4; i++) (await sut.getSurprise(query))?.id];

      expect(picks, ['new', 'old', 'new', 'old']);
    });

    test('has nothing when the only title was the last one', () async {
      final (sut, _) = newLibrary(seen: ['old']);
      await sut.getSurprise(query);

      expect(await sut.getSurprise(query), isNull);
    });

    for (final (choice, filters) in [
      (FilterChoice.played, ['IsPlayed']),
      (FilterChoice.unplayed, ['IsUnplayed']),
      (FilterChoice.resumable, ['IsUnplayed,IsResumable', 'IsPlayed,IsResumable']),
    ]) {
      test('keeps to the filter for what is ${choice.name}', () async {
        final (sut, server) = newLibrary();

        await sut.getSurprise(query.copyWith(choices: const FilterChoices().toggle(choice.group, choice.name)));

        expect([for (final request in server.requests) request.uri.queryParametersAll['filters']!.join(',')], filters);
      });
    }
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

  group('getVolumes', () {
    const files = {
      'Items': [
        {'Id': 'a1', 'Type': 'AudioBook', 'Album': 'Nine Winters'},
        {'Id': 'a2', 'Type': 'AudioBook', 'Album': 'Nine Winters'},
        {'Id': 'x', 'Type': 'AudioBook', 'Album': 'Another'},
        {'Id': 'a3', 'Type': 'AudioBook', 'Album': 'Nine Winters'},
      ],
    };
    BaseItemDto newFile(String id, {String? folder = 'f', String? album = 'Nine Winters'}) =>
        BaseItemDto({'Id': id, 'Type': 'AudioBook', 'Name': id, 'Album': ?album, 'ParentId': ?folder});

    for (final (name, file, volumes) in [
      ('gathers the files of one audiobook', newFile('a2'), ['a1', 'a2', 'a3']),
      ('leaves a file without an audiobook alone', newFile('a2', album: null), ['a2']),
      ('leaves an audiobook of one file alone', newFile('Nine Winters'), ['Nine Winters']),
      ('leaves a file alone that is not among the others', newFile('a9'), ['a9']),
      ('finds the folder of a file from a list', newFile('a1', folder: null), ['a1', 'a2', 'a3']),
    ]) {
      test(name, () async {
        final (sut, server) = newSut({
          'GET /Items': files,
          'GET /Items/a1': {'Id': 'a1', 'ParentId': 'f'},
        });

        expect((await sut.getVolumes(file)).map((volume) => volume.id), volumes);
        expect(server.to('/Items').every((request) => request.uri.queryParameters['parentId'] == 'f'), isTrue);
      });
    }

    (Library, FakeServer, List<Map<String, Object?>>) newFolder({required int comics}) {
      late FakeServer server;
      final all = [
        for (var i = 0; i < comics; i++)
          {'Id': 'c$i', 'Type': 'Book', 'SeriesName': 'Series ${(i ~/ 10).toString().padLeft(2, '0')}'},
      ];
      late final Library sut;
      (sut, server) = newSut({
        'GET /Items': () {
          final query = server.requests.last.uri.queryParameters;
          final page = all.skip(int.parse(query['startIndex'] ?? '0')).take(int.parse(query['limit']!));
          return {
            'Items': [...page],
            'TotalRecordCount': all.length,
          };
        },
      });
      return (sut, server, all);
    }

    test('finds the last series of a folder that ends where an answer does', () async {
      final (sut, _, all) = newFolder(comics: queueLimit);

      final volumes = await sut.getVolumes(BaseItemDto({...all.last, 'ParentId': 'f'}));

      expect(volumes, hasLength(10));
      expect(volumes.last.id, all.last['Id']);
    });

    test('finds a series in a folder of more comics than fit in one answer', () async {
      final (sut, server, all) = newFolder(comics: 1000);

      final volumes = await sut.getVolumes(BaseItemDto({...all[598], 'ParentId': 'f'}));

      expect(volumes.map((volume) => volume.id), [for (var i = 590; i < 600; i++) 'c$i']);
      final requests = server.to('/Items');
      expect(requests.length, lessThan(4));
      expect(requests.first.uri.queryParametersAll['sortBy']?.first, 'SeriesSortName');
    });

    test('goes on with the later files of an audiobook', () async {
      final (sut, _) = newSut({'GET /Items': files});

      expect((await sut.getFollowing(newFile('a1'))).map((file) => file.id), ['a2', 'a3']);
      expect(await sut.getFollowing(newFile('a3')), isEmpty);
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

  group('getSeriesNextUp', () {
    const special = {'Id': 'special', 'ParentIndexNumber': 0};
    const first = {'Id': 'e1', 'ParentIndexNumber': 1};
    const later = {'Id': 'e9', 'ParentIndexNumber': 3};
    for (final (reason, firstSeason, everything, expected) in [
      ('the first episode when nothing is next', [first], [special, first], 'e1'),
      ('no special that belongs before the first episode', [special, first], [special, first], 'e1'),
      ('the first episode there is a file of', <Map<String, Object?>>[], [special, later], 'e9'),
      ('a special when there is nothing else', <Map<String, Object?>>[], [special], 'special'),
    ]) {
      test('offers $reason', () async {
        final (sut, server) = newSut({
          'GET /Shows/NextUp': newPage(const []),
          'GET /Shows/s1/Episodes': Sequence([newPage(firstSeason), newPage(everything)]),
        });

        expect((await sut.getSeriesNextUp('s1'))?.id, expected);
        final asked = server.to('/Shows/s1/Episodes').map((request) => request.uri.queryParameters);
        expect(asked.first['season'], '1');
        expect(asked.map((query) => query['isMissing']), everyElement('false'));
      });
    }
  });

  test('a mark says at once how things stand with what was marked, and with nothing else', () async {
    final (sut, _) = newSut({
      'POST /UserFavoriteItems/m1': {'IsFavorite': true, 'Key': 'k1'},
    });
    const item = BaseItemDto({
      'Id': 'm1',
      'Name': 'Film',
      'UserData': {'PlayedPercentage': 40, 'Key': 'k1'},
    });
    const other = BaseItemDto({'Id': 'm2'});

    await sut.setFavorite('m1', isFavorite: true);

    expect(sut.change.applyTo(item).json, {
      'Id': 'm1',
      'Name': 'Film',
      'UserData': {'IsFavorite': true, 'Key': 'k1'},
    });
    expect(sut.change.applyTo(other), same(other));
    sut.markChanged(LibraryChange.marked(const {'m1'}));
    expect(sut.change.applyTo(item), same(item));
  });

  test('setPlayed tells lists to reload, those with the series of an episode too', () async {
    final (sut, _) = newSut({
      'POST /UserPlayedItems/e1': {'Played': true, 'Key': '77001002'},
    });

    await sut.setPlayed('e1', isPlayed: true);

    expect(sut.revision.value, 1);
    const series = BaseItemDto({
      'Id': 's1',
      'Type': 'Series',
      'UserData': {'Key': '77'},
    });
    expect(sut.change.isAbout(const [series]), isTrue);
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
