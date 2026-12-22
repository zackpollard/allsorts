import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _films = BaseItemDto({'Id': 'films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'});
const _nothing = {'Items': <Object>[], 'TotalRecordCount': 0};

void main() {
  group('list', () {
    Future<Map<String, List<String>>> ask(ItemQuery query, {String path = '/Items'}) async {
      final server = FakeServer({'GET $path': _nothing});
      await Library(client: server.client(), logger: MemoryLogger()).list(query).ensure(0);
      return server.requests.single.uri.queryParametersAll;
    }

    ItemQuery choosing(Map<FilterGroup, Set<String>> choices, {List<BaseItemKind> kinds = const []}) =>
        ItemQuery(kinds: kinds, choices: FilterChoices(choices));

    for (final (choice, name, value) in [
      (FilterChoice.unplayed, 'filters', 'IsUnplayed'),
      (FilterChoice.resumable, 'filters', 'IsResumable'),
      (FilterChoice.ended, 'seriesStatus', 'Ended'),
      (FilterChoice.subtitles, 'hasSubtitles', 'true'),
      (FilterChoice.themeVideos, 'hasThemeVideo', 'true'),
      (FilterChoice.sd, 'isHd', 'false'),
      (FilterChoice.hd, 'isHd', 'true'),
      (FilterChoice.uhd, 'is4K', 'true'),
      (FilterChoice.bluRay, 'videoTypes', 'BluRay'),
      (FilterChoice.special, 'parentIndexNumber', '0'),
    ]) {
      test('narrows down to ${choice.name}', () async {
        final asked = await ask(
          choosing({
            choice.group: {choice.name},
          }),
        );

        expect(asked[name], [value]);
      });
    }

    for (final (group, name, value) in [
      (FilterGroup.genres, 'genres', 'Drama'),
      (FilterGroup.studios, 'studios', 'Blue, Red and Co'),
      (FilterGroup.years, 'years', '1999'),
      (FilterGroup.ratings, 'officialRatings', 'PG-13'),
      (FilterGroup.tags, 'tags', 'heist'),
      (FilterGroup.audio, 'audioLanguages', 'dan'),
      (FilterGroup.subtitles, 'subtitleLanguages', 'eng'),
    ]) {
      test('narrows down by ${group.name}', () async {
        expect(
          (await ask(
            choosing({
              group: {value},
            }),
          ))[name],
          [value],
        );
      });
    }

    for (final (chosen, missing, unaired) in [
      (<String>{}, 'false', null),
      ({'missing'}, 'true', 'false'),
      ({'unaired'}, null, 'true'),
      ({'missing', 'unaired'}, 'true', null),
    ]) {
      test('shows episodes the server lacks only when asked for: $chosen', () async {
        final asked = await ask(
          choosing({if (chosen.isNotEmpty) FilterGroup.episodes: chosen}, kinds: const [BaseItemKind.episode]),
        );

        expect((asked['isMissing']?.single, asked['isUnaired']?.single), (missing, unaired));
      });
    }

    test('adds what the viewer chose to what the list is about', () async {
      final asked = await ask(
        const ItemQuery(
          filters: {ItemFilter.isFavorite},
          choices: FilterChoices({
            FilterGroup.status: {'unplayed'},
          }),
        ),
      );

      expect(asked['filters'], ['IsFavorite', 'IsUnplayed']);
    });

    for (final (query, value) in [
      (const ItemQuery(parentId: 'films'), null),
      (const ItemQuery(genreIds: ['g1']), ['false']),
      (const ItemQuery(term: 'sea'), ['false']),
    ]) {
      test('leaves folding films into collections to the server only inside a library: $value', () async {
        expect((await ask(query))['collapseBoxSetItems'], value);
      });
    }

    for (final (kind, path) in [
      (BaseItemKind.studio, '/Studios'),
      (BaseItemKind.genre, '/Genres'),
      (BaseItemKind.person, '/Persons'),
      (BaseItemKind.musicArtist, '/Artists'),
    ]) {
      test('asks $path for ${kind.value}', () async {
        final query = ItemQuery(kinds: [kind], filters: const {ItemFilter.isFavorite}, startsWith: 'M', term: 'sea');

        final asked = await ask(query, path: path);

        expect(asked['isFavorite'], ['true']);
        expect(asked['nameStartsWith'], ['M']);
        expect(asked['searchTerm'], ['sea']);
      });
    }

    test('names the kinds that studios have to contain', () async {
      const query = ItemQuery(parentId: 'films', kinds: [BaseItemKind.studio], containing: [BaseItemKind.movie]);

      expect((await ask(query, path: '/Studios'))['includeItemTypes'], ['Movie']);
    });

    test('asks for a random order once, and keeps it when loading again', () async {
      final server = FakeServer({
        'GET /Items': Sequence([
          {
            'Items': [
              {'Id': 'c'},
              {'Id': 'gone'},
              {'Id': 'a'},
              {'Id': 'b'},
            ],
          },
          // The server puts them in its own order, and one was deleted meanwhile.
          {
            'Items': [
              {'Id': 'a'},
              {'Id': 'b'},
              {'Id': 'c'},
            ],
          },
        ]),
      });
      final sut = Library(client: server.client(), logger: MemoryLogger()).list(const ItemQuery(sort: ItemSort.random));

      await sut.ensure(0);
      final first = [for (var i = 0; i < sut.total!; i++) sut[i]?.id];
      sut.refresh();
      await sut.ensure(0);

      expect(first, ['c', 'a', 'b']);
      expect([for (var i = 0; i < sut.total!; i++) sut[i]?.id], first);
      expect(server.requests.where((request) => request.uri.queryParameters['sortBy'] == 'Random'), hasLength(1));
      expect(server.requests.first.uri.queryParameters['enableImages'], 'false');
    });

    test('asks once for a random order when the list changes before it is there', () async {
      final order = Completer<Object?>();
      final server = FakeServer({
        'GET /Items': Sequence([
          order,
          {
            'Items': [
              {'Id': 'a'},
            ],
          },
        ]),
      });
      final sut = Library(client: server.client(), logger: MemoryLogger()).list(const ItemQuery(sort: ItemSort.random));

      final early = sut.ensure(0);
      sut.refresh();
      final late = sut.ensure(0);
      order.complete({
        'Items': [
          {'Id': 'a'},
        ],
      });
      await Future.wait([early, late]);

      expect(sut[0]?.id, 'a');
      expect(server.requests.where((request) => request.uri.queryParameters['sortBy'] == 'Random'), hasLength(1));
    });

    test('asks for a random order again after a failure', () async {
      final server = FakeServer({
        'GET /Items': Sequence([
          500,
          {
            'Items': [
              {'Id': 'a'},
            ],
          },
        ]),
      });
      final sut = Library(client: server.client(), logger: MemoryLogger()).list(const ItemQuery(sort: ItemSort.random));

      await sut.ensure(0);
      expect(sut.failure, isA<RequestRejected>());
      await sut.retry(0);

      expect(sut[0]?.id, 'a');
    });
  });

  group('ItemQuery', () {
    test('orders episodes by their series first', () {
      expect(ItemSort.name.fieldsFor(const [BaseItemKind.episode]), [ItemSortBy.seriesSortName, ItemSortBy.sortName]);
    });

    test('takes the last episode watched for when a series was watched', () {
      expect(ItemSort.played.fieldsFor(const [BaseItemKind.series]).first, ItemSortBy.seriesDatePlayed);
      expect(ItemSort.played.fieldsFor(const [BaseItemKind.movie]).first, ItemSortBy.datePlayed);
    });

    test('offers a mixed list the orders of all its kinds', () {
      const sut = ItemQuery(kinds: [BaseItemKind.movie, BaseItemKind.series]);

      expect(sut.sorts, containsAll([ItemSort.critics, ItemSort.episodeAdded, ItemSort.runtime]));
      expect(sut.filterGroups, containsAll([FilterGroup.seriesStatus, FilterGroup.studios]));
      expect(sut.filterGroups, isNot(contains(FilterGroup.episodes)));
    });

    test('has nothing to choose for lists of studios', () {
      const sut = ItemQuery(kinds: [BaseItemKind.studio]);

      expect(sut.sorts, [ItemSort.name]);
      expect(sut.filterGroups, isEmpty);
    });

    for (final (name, query, kinds) in [
      ('films as they are', ItemQuery.inside(_films), [BaseItemKind.movie]),
      (
        'the episodes of a series library',
        const ItemQuery(parentId: 'tv', kinds: [BaseItemKind.series]),
        [BaseItemKind.episode],
      ),
      ('nothing for a genre of series', const ItemQuery(kinds: [BaseItemKind.series], genreIds: ['g1']), null),
      ('nothing for collections', const ItemQuery(parentId: 'sets', kinds: [BaseItemKind.boxSet]), null),
    ]) {
      test('plays $name', () => expect(query.playable?.kinds, kinds));
    }

    for (final (name, query, canSurprise) in [
      ('films', ItemQuery.inside(_films), true),
      (
        'films and series of a genre',
        const ItemQuery(kinds: [BaseItemKind.movie, BaseItemKind.series], genreIds: ['g1']),
        true,
      ),
      ('collections', const ItemQuery(kinds: [BaseItemKind.boxSet]), false),
      ('folders', const ItemQuery(parentId: 'f1', isRecursive: false), false),
      ('what was searched for', const ItemQuery(kinds: [BaseItemKind.movie], term: 'sea'), false),
    ]) {
      test(
        '${canSurprise ? 'picks' : 'does not pick'} at random from $name',
        () => expect(query.canSurprise, canSurprise),
      );
    }

    test('plays everything below a folder', () {
      final sut = ItemQuery.inside(const BaseItemDto({'Id': 'f1', 'Type': 'Folder'})).playable!;

      expect(sut.isRecursive, isTrue);
      expect(sut.kinds, contains(BaseItemKind.video));
      expect(sut.kinds, isNot(contains(BaseItemKind.series)));
    });
  });

  group('FilterChoices', () {
    test('chooses and takes away', () {
      final sut = const FilterChoices().toggle(FilterGroup.genres, 'Drama').toggle(FilterGroup.genres, 'Comedy');

      expect(sut[FilterGroup.genres], {'Drama', 'Comedy'});
      expect(sut.count, 1);
      expect(sut.toggle(FilterGroup.genres, 'Drama').toggle(FilterGroup.genres, 'Comedy').isEmpty, isTrue);
    });

    for (final (first, second) in [
      (FilterChoice.played, FilterChoice.unplayed),
      (FilterChoice.hd, FilterChoice.sd),
      (FilterChoice.sd, FilterChoice.hd),
    ]) {
      test('${second.name} replaces ${first.name}', () {
        final sut = const FilterChoices().toggle(first.group, first.name).toggle(second.group, second.name);

        expect((sut.has(first), sut.has(second)), (false, true));
      });
    }
  });

  group('FilterOptions', () {
    test('asks once for the four that come together, with the newest years first', () async {
      final server = FakeServer({
        'GET /Items/Filters': {
          'Genres': ['Drama'],
          'Years': [1999, 2004],
        },
      });
      final sut = Library(client: server.client(), logger: MemoryLogger()).filterOptions(ItemQuery.inside(_films));

      expect((await sut.get(FilterGroup.years)).map((option) => option.label), ['2004', '1999']);
      expect((await sut.get(FilterGroup.genres)).single.value, 'Drama');
      expect(server.requests.single.uri.queryParameters, {'parentId': 'films', 'includeItemTypes': 'Movie'});
    });

    test('gathers them from every library for a list that is from no library in particular', () async {
      final server = FakeServer({
        'GET /UserViews': {
          'Items': [
            {'Id': 'films'},
            {'Id': 'series'},
            {'Id': 'music'},
          ],
        },
        'GET http://server/Items/Filters?parentId=films': {
          'Genres': ['Drama', 'War'],
          'Years': [2004],
          'OfficialRatings': ['PG'],
          'Tags': ['night'],
        },
        'GET http://server/Items/Filters?parentId=series': {
          'Genres': ['Drama', 'Comedy'],
          'Years': [1999, 2010],
        },
        'GET http://server/Items/Filters?parentId=music': <String, Object?>{},
      });
      final sut = Library(client: server.client(), logger: MemoryLogger()).filterOptions(const ItemQuery(tags: ['a']));

      Future<List<String>> labels(FilterGroup group) async => [for (final option in await sut.get(group)) option.label];
      expect(await labels(FilterGroup.genres), ['Comedy', 'Drama', 'War']);
      expect(await labels(FilterGroup.years), ['2010', '2004', '1999']);
      expect(await labels(FilterGroup.ratings), ['PG']);
      expect(await labels(FilterGroup.tags), ['night']);
      expect(server.to('/Items/Filters'), hasLength(3));
    });

    test('names languages, and asks again after a failure', () async {
      final server = FakeServer({
        'GET /Items/Filters2': Sequence([
          500,
          {
            'AudioLanguages': [
              {'Name': 'Danish (dan)', 'Value': 'dan'},
            ],
          },
        ]),
      });
      final sut = Library(client: server.client(), logger: MemoryLogger()).filterOptions(const ItemQuery());

      await expectLater(sut.get(FilterGroup.audio), throwsA(isA<RequestRejected>()));

      expect(await sut.get(FilterGroup.audio), [(value: 'dan', label: 'Danish (dan)')]);
    });
  });

  group('ListSettings', () {
    const name = 'films-movies';
    const preferences = '/DisplayPreferences/usersettings';
    late FakeServer server;
    late MemoryStore store;

    Future<ListSettings> newSut({String? order, String? view}) async {
      server = FakeServer({
        'GET /Users/Me': <String, Object?>{},
        'GET $preferences': {
          'CustomPrefs': {name: ?order, '$name-_view': ?view},
        },
        'POST $preferences': 204,
      });
      final profile = Profile(client: server.client(), logger: MemoryLogger());
      await profile.load();
      return ListSettings(profile: profile, preferences: PersonPreferences(store, 'u1'), name: name);
    }

    setUp(() => store = MemoryStore());

    test('uses the order an official app left', () async {
      final sut = await newSut(order: '{"SortBy":"DateCreated,SortName,ProductionYear","SortOrder":"Ascending"}');

      final query = sut.restore(ItemQuery.inside(_films));

      expect((query.sort, query.order), (ItemSort.added, SortOrder.ascending));
    });

    for (final (reason, stored) in [
      ('is damaged', '{"SortBy":'),
      ('is unknown here', '{"SortBy":"VideoBitRate","SortOrder":"Ascending"}'),
      ('does not suit the list', '{"SortBy":"DateLastContentAdded","SortOrder":"Ascending"}'),
    ]) {
      test('starts by name when the order $reason', () async {
        expect((await newSut(order: stored)).restore(ItemQuery.inside(_films)).sort, ItemSort.name);
      });
    }

    test('saves the order where the official apps look for it', () async {
      final sut = await newSut();

      sut.saveOrder(ItemQuery.inside(_films).copyWith(sort: ItemSort.critics));
      await pumpEventQueue();

      final body = server.requests.last.body! as Map<String, Object?>;
      expect((body['CustomPrefs']! as Map)[name], '{"SortBy":"CriticRating,SortName","SortOrder":"Descending"}');
    });

    test('keeps what was chosen on this device', () async {
      final chosen = ItemQuery.inside(_films).copyWith(
        choices: const FilterChoices({
          FilterGroup.genres: {'Drama'},
        }),
      );
      (await newSut()).saveChoices(chosen);

      final restored = (await newSut()).restore(ItemQuery.inside(_films));

      expect(restored.choices[FilterGroup.genres], {'Drama'});
      expect(server.requests.where((request) => request.method == 'POST'), isEmpty);
    });

    for (final (view, isWide) in [('ThumbCard', true), ('Poster', false), ('Banner', null), (null, null)]) {
      test('reads the pictures $view as wide: $isWide', () async {
        expect((await newSut(view: view)).isWide, isWide);
      });
    }
  });

  group('PagedList', () {
    /// Ten to a page. Each version of the list answers with its own numbers.
    (PagedList<int>, List<int> starts) newSut({List<int> totals = const [25]}) {
      final starts = <int>[];
      var version = 0;
      final sut = PagedList<int>(
        pageSize: 10,
        load: (start, limit) async {
          starts.add(start);
          final total = totals[version < totals.length ? version++ : totals.length - 1];
          return (items: [for (var i = start; i < start + limit && i < total; i++) i], total: total);
        },
      );
      return (sut, starts);
    }

    test('drops what lies past a shorter end, and fills up again', () async {
      final (sut, _) = newSut(totals: [25, 25, 0, 5]);
      await sut.ensure(0);
      await sut.ensure(20);

      sut.refresh();
      await sut.ensure(20);
      expect((sut.total, sut[3], sut[22]), (0, null, null));
      sut.refresh();
      await sut.ensure(0);

      expect((sut.total, sut[3]), (5, 3));
    });

    test('ignores an answer from before a refresh', () async {
      final held = [Completer<({List<int> items, int total})>(), Completer<({List<int> items, int total})>()];
      var asked = 0;
      final sut = PagedList<int>(pageSize: 10, load: (_, _) => held[asked++].future);
      unawaited(sut.ensure(0));
      sut.refresh();
      final newest = sut.ensure(0);

      held[1].complete((items: [2], total: 1));
      await newest;
      held[0].complete((items: [1], total: 1));
      await pumpEventQueue();

      expect(sut[0], 2);
    });

    test('finds something that moved to a neighbouring page', () async {
      final (sut, _) = newSut(totals: [100]);
      await sut.ensure(10);
      await sut.ensure(20);

      expect(sut.find((item) => item == 19, near: 20), 19);
      expect(sut.find((item) => item == 55, near: 20), isNull);
    });

    test('take waits for pages already on their way', () async {
      final (sut, starts) = newSut();
      unawaited(sut.ensure(0));

      expect(await sut.take(300), hasLength(25));
      expect(starts, [0, 10, 20]);
    });

    test('take fails when a page does', () {
      final sut = PagedList<int>(pageSize: 10, load: (_, _) async => throw const ServerUnreachable(''));

      expect(sut.take(5), throwsA(isA<ServerUnreachable>()));
    });
  });
}
