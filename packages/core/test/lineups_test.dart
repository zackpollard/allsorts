import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

(Lineups, FakeServer) newSut(Map<String, Object?> answers) {
  final server = FakeServer(answers);
  final client = server.client();
  return (
    Lineups(
      client: client,
      library: Library(client: client, logger: MemoryLogger()),
    ),
    server,
  );
}

Map<String, Object?> newPage(List<Map<String, Object?>> items) => {'Items': items, 'TotalRecordCount': items.length};

Map<String, Object?> newEpisode(String id, {bool isPlayed = false, Duration position = Duration.zero}) => {
  'Id': id,
  'Type': 'Episode',
  'SeriesId': 's1',
  'UserData': {'Played': isPlayed, 'PlaybackPositionTicks': position.inTicks},
};

Iterable<String?> idsOf(Lineup lineup) => lineup.items.map((item) => item.id);

void main() {
  const series = BaseItemDto({'Id': 's1', 'Type': 'Series'});
  const season = BaseItemDto({'Id': 'season', 'Type': 'Season', 'SeriesId': 's1'});
  const collection = BaseItemDto({'Id': 'c1', 'Type': 'BoxSet'});

  group('of', () {
    test('carries on with a series where it was left', () async {
      final (sut, _) = newSut({
        'GET /Shows/NextUp': newPage([newEpisode('e2', position: const Duration(minutes: 5))]),
        'GET /Shows/s1/Episodes': newPage([newEpisode('e2'), newEpisode('e3')]),
      });

      final lineup = await sut.of(series);

      expect(idsOf(lineup), ['e2', 'e3']);
      expect((lineup.start, lineup.from), (0, const Duration(minutes: 5)));
    });

    test('has nothing to play in a series without episodes', () async {
      final (sut, _) = newSut({'GET /Shows/NextUp': newPage(const []), 'GET /Shows/s1/Episodes': newPage(const [])});

      expect((await sut.of(series)).items, isEmpty);
    });

    test('starts a season at the first episode that was not watched', () async {
      final (sut, server) = newSut({
        'GET /Shows/s1/Episodes': newPage([
          newEpisode('e1', isPlayed: true),
          newEpisode('e2', position: const Duration(minutes: 5)),
        ]),
      });

      final lineup = await sut.of(season);

      expect(idsOf(lineup), ['e1', 'e2']);
      expect((lineup.start, lineup.from), (1, const Duration(minutes: 5)));
      expect(server.requests.single.uri.queryParameters, containsPair('seasonId', 'season'));
    });

    test('starts a season that was watched from its beginning', () async {
      final (sut, _) = newSut({
        'GET /Shows/s1/Episodes': newPage([newEpisode('e1', isPlayed: true)]),
      });

      expect((await sut.of(season)).start, 0);
    });

    test('keeps the order of a collection, with series and folders opened up', () async {
      final (sut, _) = newSut({
        'GET /Items': Sequence([
          newPage(const [
            {'Id': 'm2', 'Type': 'Movie'},
            {'Id': 's1', 'Type': 'Series'},
            {'Id': 'book', 'Type': 'Book'},
            {'Id': 'inner', 'Type': 'BoxSet'},
            {'Id': 'm1', 'Type': 'Movie'},
          ]),
          newPage(const [
            {'Id': 'm3', 'Type': 'Movie'},
          ]),
        ]),
        'GET /Shows/s1/Episodes': newPage([newEpisode('e1')]),
      });

      expect(idsOf(await sut.of(collection)), ['m2', 'e1', 'm3', 'm1']);
    });

    test('starts a series in a collection with its first episode, however many specials come before it', () async {
      final (sut, _) = newSut({
        'GET /Items': newPage(const [
          {'Id': 's1', 'Type': 'Series'},
        ]),
        'GET /Shows/s1/Episodes': (ApiRequest request) => switch (request.uri.queryParameters) {
          {'season': '1'} || {'startItemId': 'e1'} => newPage([newEpisode('e1'), newEpisode('e2')]),
          _ => newPage([
            for (var i = 0; i < followingLimit; i++) {...newEpisode('special$i'), 'ParentIndexNumber': 0},
          ]),
        },
      });

      expect(idsOf(await sut.of(collection)), ['e1', 'e2']);
    });

    test('starts each series of a library with its first season, and leaves its specials for the end', () async {
      Map<String, Object?> newEpisodeOf(String series, String id, {int season = 1}) => {
        ...newEpisode(id),
        'SeriesId': series,
        'ParentIndexNumber': season,
      };
      final (sut, _) = newSut({
        'GET /Items': newPage([
          newEpisodeOf('s1', 'special1', season: 0),
          newEpisodeOf('s1', 'special2', season: 0),
          newEpisodeOf('s1', 'e1'),
          newEpisodeOf('s2', 'only special', season: 0),
          newEpisodeOf('s3', 'special3', season: 0),
          newEpisodeOf('s3', 'e3'),
        ]),
      });

      final lineup = await sut.of(const BaseItemDto({'Id': 'x', 'Type': 'CollectionFolder'}));

      expect(idsOf(lineup), ['e1', 'special1', 'special2', 'only special', 'e3', 'special3']);
    });

    for (final (type, name, sort) in [
      ('MusicArtist', 'artistIds', 'Album'),
      ('MusicGenre', 'genreIds', 'Album'),
      ('Genre', 'genreIds', 'SeriesSortName'),
      ('Studio', 'studioIds', 'SeriesSortName'),
      ('Person', 'personIds', 'SeriesSortName'),
      ('Folder', 'parentId', 'SeriesSortName'),
      ('MusicAlbum', 'parentId', 'Album'),
    ]) {
      test('asks for what a $type holds', () async {
        final (sut, server) = newSut({'GET /Items': newPage(const [])});

        await sut.of(BaseItemDto({'Id': 'x', 'Type': type}));

        final query = server.requests.single.uri.queryParametersAll;
        expect(query[name], ['x']);
        expect(query['sortBy']!.first, sort);
        expect(query['sortBy'], contains('SortName'));
        expect({'artistIds', 'genreIds', 'studioIds', 'personIds', 'parentId'}.where(query.containsKey), [name]);
      });
    }
  });

  group('shuffled', () {
    test('asks for the episodes of a series in any order', () async {
      final (sut, server) = newSut({
        'GET /Shows/s1/Episodes': newPage([newEpisode('e5'), newEpisode('e1')]),
      });

      expect(idsOf(await sut.shuffled(series)), ['e5', 'e1']);
      expect(server.requests.single.uri.queryParameters, containsPair('sortBy', 'Random'));
      expect(server.requests.single.uri.queryParameters, containsPair('isMissing', 'false'));
    });

    test('keeps to one season', () async {
      final (sut, server) = newSut({
        'GET /Shows/s1/Episodes': newPage([newEpisode('e1')]),
      });

      await sut.shuffled(season);

      expect(server.requests.single.uri.queryParameters, containsPair('seasonId', 'season'));
    });

    test('asks for the contents of anything else in any order', () async {
      final (sut, server) = newSut({'GET /Items': newPage(const [])});

      await sut.shuffled(collection);

      expect(server.requests.single.uri.queryParametersAll['sortBy'], ['Random']);
    });
  });

  group('inPlaylist', () {
    test('starts at the chosen entry, where it was left, with those before it to go back to', () async {
      final (sut, server) = newSut({
        'GET /Playlists/p1/Items': newPage([
          for (var i = 0; i < entriesBefore; i++) newEpisode('b$i'),
          newEpisode('e7', position: const Duration(minutes: 5)),
          newEpisode('e8'),
        ]),
      });

      final lineup = await sut.inPlaylist('p1', index: entriesBefore + 6);

      expect(lineup.items[lineup.start].id, 'e7');
      expect(lineup.from, const Duration(minutes: 5));
      expect(server.requests.single.uri.queryParameters, containsPair('startIndex', '6'));
    });

    test('has nothing to play when the entry is gone', () async {
      final (sut, _) = newSut({
        'GET /Playlists/p1/Items': newPage([newEpisode('e1')]),
      });

      expect((await sut.inPlaylist('p1', index: 1)).items, isEmpty);
    });
  });
}
