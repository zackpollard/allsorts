import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'library_test.dart' show newPage;

(Music, FakeServer) newSut(Map<String, Object?> answers, {KeyValueStore? store}) {
  final server = FakeServer(answers);
  final client = server.client();
  final logger = MemoryLogger();
  final music = Music(
    client: client,
    library: Library(client: client, logger: logger),
    logger: logger,
    store: store ?? MemoryStore(),
    accountId: 'p',
  );
  return (music, server);
}

Map<String, Object?> _song(int number, {int? disc, String artist = 'a1'}) => {
  'Id': 's$number',
  'Type': 'Audio',
  'ParentIndexNumber': ?disc,
  'ArtistItems': [
    {'Id': artist},
  ],
};

const _album = {
  'Id': 'al1',
  'Type': 'MusicAlbum',
  'AlbumArtists': [
    {'Id': 'a1', 'Name': 'Someone'},
  ],
};

void main() {
  group('list', () {
    test('asks for what the filter, the letter and the order say', () async {
      final (sut, server) = newSut({'GET /Items': newPage(const [])});

      await sut
          .list(
            const MusicQuery(
              MusicKind.albums,
              parentId: 'v1',
              sort: MusicSort.added,
              isReversed: true,
              startsWith: 'M',
              choices: FilterChoices({
                FilterGroup.liked: {'liked'},
                FilterGroup.genres: {'Rock'},
                FilterGroup.years: {'1990', '1991'},
                FilterGroup.ratings: {'PG'},
                FilterGroup.tags: {'live'},
              }),
            ),
          )
          .ensure(0);

      final query = server.requests.single.uri.queryParametersAll;
      expect(query['includeItemTypes'], ['MusicAlbum']);
      expect(query['parentId'], ['v1']);
      expect(query['sortBy'], ['DateCreated', 'SortName']);
      expect(query['sortOrder'], ['Ascending']);
      expect(query['nameStartsWith'], ['M']);
      expect(query['filters'], ['IsFavorite']);
      expect(query['genres'], ['Rock']);
      expect(query['years'], ['1990', '1991']);
      expect(query['officialRatings'], ['PG']);
      expect(query['tags'], ['live']);
    });

    for (final (kind, path) in [
      (MusicKind.artists, '/Artists'),
      (MusicKind.albumArtists, '/Artists/AlbumArtists'),
      (MusicKind.playlists, '/Items'),
      (MusicKind.genres, '/Genres'),
    ]) {
      test('gets ${kind.name} from $path', () async {
        final (sut, server) = newSut({
          'GET $path': newPage([
            {'Id': 'x'},
          ]),
        });

        final list = sut.list(MusicQuery(kind, parentId: 'v1', startsWith: '#'));
        await list.ensure(0);

        expect(list.total, 1);
        expect(server.requests.single.uri.queryParameters['parentId'], 'v1');
      });
    }

    test('finds where the names with a letter start', () async {
      final (sut, server) = newSut({
        'GET /Artists': {'Items': const <Object>[], 'TotalRecordCount': 24},
      });

      expect(await sut.findLetter(const MusicQuery(MusicKind.artists, parentId: 'v1'), 'B'), 24);

      final query = server.requests.single.uri.queryParameters;
      expect((query['parentId'], query['nameLessThan']), ('v1', 'B'));
    });

    test('counts what other choices would leave of a list, without loading that', () async {
      final (sut, server) = newSut({
        'GET /Artists': {'Items': const <Object>[], 'TotalRecordCount': 7},
      });
      final count = sut.choiceCount(const MusicQuery(MusicKind.artists, parentId: 'v1'), known: 40);
      expect(count.total.value, 40);

      await count.ask(const FilterChoices().toggle(FilterGroup.liked, FilterChoice.liked.name));

      expect(count.total.value, 7);
      final query = server.requests.single.uri.queryParameters;
      expect((query['parentId'], query['filters'], query['limit']), ('v1', 'IsFavorite', '1'));
    });

    test('leaves out the playlists of films', () async {
      final (sut, server) = newSut({'GET /Items': newPage(const [])});

      await sut.list(const MusicQuery(MusicKind.playlists)).ensure(0);

      expect(server.requests.single.uri.queryParameters['mediaTypes'], 'Audio');
    });

    test('believes the items when the server gives no total', () async {
      final (sut, _) = newSut({
        'GET /Genres': newPage([
          {'Id': 'g1'},
          {'Id': 'g2'},
        ], total: 0),
      });

      final list = sut.list(const MusicQuery(MusicKind.genres));
      await list.ensure(0);

      expect(list.total, 2);
    });

    test('is one page when random, because the server mixes every page again', () async {
      final (sut, server) = newSut({
        'GET /Items': newPage([_song(1), _song(2)], total: 20000),
      });

      final list = sut.list(const MusicQuery(MusicKind.songs, sort: MusicSort.random));
      await list.ensure(0);

      expect(list.total, 2);
      expect(server.requests.single.uri.queryParameters['limit'], '$queueLimit');
    });
  });

  test('remembers the order of each list in each library', () {
    final store = MemoryStore();
    final (first, _) = newSut(const {}, store: store);
    first.sortOf('v1', MusicKind.songs).value = MusicSort.plays;
    first.isReversed('v1', MusicKind.songs).value = true;
    final (sut, _) = newSut(const {}, store: store);

    expect(sut.sortOf('v1', MusicKind.songs).value, MusicSort.plays);
    expect(sut.isReversed('v1', MusicKind.songs).value, isTrue);
    expect(sut.sortOf('v2', MusicKind.songs).value, MusicSort.album);
    expect(sut.sortOf('v1', MusicKind.albums).value, MusicSort.name);
  });

  group('getSuggestions', () {
    test('leaves out what is empty or fails', () async {
      final (sut, _) = newSut({
        'GET /Items/Latest': [_album],
        'GET /Items': newPage(const []),
        'GET /Artists': 500,
      });

      expect((await sut.getSuggestions('v1')).map((shelf) => shelf.kind), [MusicShelfKind.latest]);
    });

    test('fails when nothing could be loaded', () {
      final (sut, _) = newSut(const {
        'GET /Items/Latest': ServerUnreachable(''),
        'GET /Items': ServerUnreachable(''),
        'GET /Artists': ServerUnreachable(''),
      });

      expect(sut.getSuggestions('v1'), throwsA(isA<ServerUnreachable>()));
    });
  });

  group('getAlbum', () {
    test('shows the album even when its extras fail', () async {
      final (sut, _) = newSut({
        'GET /Items/al1': _album,
        'GET /Items/al1/Similar': 500,
        'GET /Items': newPage([_song(1)]),
      });

      final page = await sut.getAlbum('al1');

      expect(page.tracks, hasLength(1));
      expect(page.similar, isEmpty);
    });

    test('fails without its tracks', () {
      final (sut, _) = newSut({'GET /Items/al1': _album, 'GET /Items': 500, 'GET /Items/al1/Similar': 500});

      expect(sut.getAlbum('al1'), throwsA(isA<RequestRejected>()));
    });
  });

  test('getArtist keeps what it is on apart from what it made', () async {
    final (sut, server) = newSut({
      'GET /Items/a1': {'Id': 'a1', 'Type': 'MusicArtist'},
      'GET /Items': newPage([_album]),
      'GET /Items/a1/Similar': newPage(const []),
    });

    await sut.getArtist('a1');

    final asked = server.to('/Items').map((request) => request.uri.queryParameters);
    expect(asked.where((query) => query['albumArtistIds'] == 'a1'), hasLength(1));
    expect(asked.where((query) => query['contributingArtistIds'] == 'a1'), hasLength(1));
  });

  group('getSongs', () {
    for (final (type, field) in [
      ('MusicAlbum', 'parentId'),
      ('MusicArtist', 'artistIds'),
      ('MusicGenre', 'genreIds'),
      ('Playlist', 'parentId'),
    ]) {
      test('looks up the songs of a $type by $field', () async {
        final (sut, server) = newSut({'GET /Items': newPage(const [])});

        await sut.getSongs(BaseItemDto({'Id': 'x', 'Type': type}), isShuffled: true);

        final query = server.requests.single.uri.queryParameters;
        expect({'parentId', 'artistIds', 'genreIds'}.where(query.containsKey), [field]);
        expect(query['sortBy'], 'Random');
      });
    }

    test('a playlist keeps its own order', () async {
      final (sut, server) = newSut({
        'GET /Playlists/x/Items': newPage([_song(2), _song(1)]),
      });

      final songs = await sut.getSongs(const BaseItemDto({'Id': 'x', 'Type': 'Playlist'}));

      expect([for (final song in songs) song.id], ['s2', 's1']);
      expect(server.requests, hasLength(1));
    });

    test('a song is its own', () async {
      final (sut, server) = newSut(const {});

      expect(await sut.getSongs(BaseItemDto(_song(1))), hasLength(1));
      expect(server.requests, isEmpty);
    });
  });

  group('getFollowing', () {
    test('has what comes after a song on its album', () async {
      final (sut, server) = newSut({
        'GET /Items': newPage([_song(1), _song(2), _song(3), _song(4)]),
      });

      final songs = await sut.getFollowing(BaseItemDto({..._song(2), 'AlbumId': 'al1'}));

      expect([for (final song in songs) song.id], ['s3', 's4']);
      final query = server.requests.single.uri.queryParametersAll;
      expect(query['parentId'], ['al1']);
      expect(query['sortBy'], ['ParentIndexNumber', 'IndexNumber', 'SortName']);
    });

    test('is empty for a song that is not on one', () async {
      final (sut, server) = newSut({
        'GET /Items': newPage([_song(1), _song(3)]),
      });

      expect(await sut.getFollowing(BaseItemDto(_song(2))), isEmpty);
      expect(server.requests, isEmpty);
      expect(await sut.getFollowing(BaseItemDto({..._song(2), 'AlbumId': 'al1'})), isEmpty);
    });
  });

  group('getLyrics', () {
    test('a song without lyrics is no failure', () async {
      final (sut, _) = newSut(const {'GET /Audio/s1/Lyrics': 404, 'GET /Audio/s2/Lyrics': 500});

      expect(await sut.getLyrics('s1'), isNull);
      expect(sut.getLyrics('s2'), throwsA(isA<RequestRejected>()));
    });
  });

  group('mapDiscs', () {
    for (final (name, discs, expected) in [
      ('one disc needs no heading', [1, 1, null], const <int, int>{}),
      ('several do', [1, 1, 2, 3], {0: 1, 2: 2, 3: 3}),
      ('so does a second disc by itself', [2, 2], {0: 2}),
    ]) {
      test(name, () {
        expect(mapDiscs([for (final (index, disc) in discs.indexed) BaseItemDto(_song(index, disc: disc))]), expected);
      });
    }
  });

  test('hasGuests is true as soon as one song has other artists', () {
    BaseItemDto song(String artist) => BaseItemDto(_song(1, artist: artist));

    expect(hasGuests(const BaseItemDto(_album), [song('a1'), song('a1')]), isFalse);
    expect(hasGuests(const BaseItemDto(_album), [song('a1'), song('a2')]), isTrue);
  });
}
