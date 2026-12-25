import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

(BatchEditor, FakeServer, Library) newSut(Map<String, Object?> answers) {
  final server = FakeServer(answers);
  final client = server.client();
  final library = Library(client: client, logger: MemoryLogger());
  final sut = BatchEditor(
    client: client,
    library: library,
    editor: ItemEditor(client: client, library: library),
    playlists: Playlists(client: client, library: library, userId: 'me'),
    collections: Collections(client: client, library: library),
  );
  return (sut, server, library);
}

BaseItemDto newFilm(String id, {Map<String, Object?> data = const {}}) =>
    BaseItemDto({'Id': id, 'Type': 'Movie', 'UserData': data});

Map<String, Object?> newPage(List<Map<String, Object?>> items) => {'Items': items};

void main() {
  late BatchWork work;
  setUp(() => work = BatchWork());

  /// The ids of those that are left, whether something failed and whether that can be undone.
  (String, bool, bool) read(BatchResult result) =>
      (result.left.map((title) => title.id).join(' '), result.failure != null, result.undo != null);

  group('setPlayed', () {
    test('marks those that were not, and tells lists once', () async {
      final (sut, server, library) = newSut({
        'POST /UserPlayedItems/a': <String, Object?>{},
        'POST /UserPlayedItems/c': <String, Object?>{},
      });
      final titles = [
        newFilm('a'),
        newFilm('b', data: {'Played': true}),
        newFilm('c'),
      ];

      final result = await sut.setPlayed(titles, isPlayed: true, work: work);

      expect(server.changes, unorderedEquals(['POST /UserPlayedItems/a', 'POST /UserPlayedItems/c']));
      expect(read(result), ('', false, true));
      expect((work.done.value, library.revision.value), (3, 1));
      expect(library.change.isAbout([titles.first]), isTrue);
      expect(library.change.isAbout([newFilm('other')]), isFalse);
    });

    test('undo puts back how far each had been watched', () async {
      final (sut, server, library) = newSut({
        for (final id in ['new', 'begun']) ...{
          'POST /UserPlayedItems/$id': <String, Object?>{},
          'DELETE /UserPlayedItems/$id': <String, Object?>{},
        },
        'POST /UserItems/begun/UserData': <String, Object?>{},
      });
      final begun = newFilm(
        'begun',
        data: {'PlaybackPositionTicks': 600, 'PlayCount': 2, 'LastPlayedDate': '2026-01-02T03:04:05Z'},
      );
      final result = await sut.setPlayed([newFilm('new'), begun], isPlayed: true, work: work);
      server.requests.clear();

      await result.undo!();

      expect(
        server.changes,
        unorderedEquals([
          'DELETE /UserPlayedItems/new',
          'DELETE /UserPlayedItems/begun',
          'POST /UserItems/begun/UserData',
        ]),
      );
      expect(server.to('/UserItems/begun/UserData').single.body, {
        'Played': false,
        'PlayCount': 2,
        'PlaybackPositionTicks': 600,
        'LastPlayedDate': '2026-01-02T03:04:05.000Z',
      });
      expect(library.revision.value, 2);
    });

    test('undo after unwatched has them watched as often as before', () async {
      final (sut, server, _) = newSut({
        'DELETE /UserPlayedItems/a': <String, Object?>{},
        'POST /UserItems/a/UserData': <String, Object?>{},
      });
      final titles = [
        newFilm('a', data: {'Played': true, 'PlayCount': 3, 'PlaybackPositionTicks': 0}),
      ];
      final result = await sut.setPlayed(titles, isPlayed: false, work: work);
      server.requests.clear();

      await result.undo!();

      expect(server.changes, ['POST /UserItems/a/UserData']);
      expect(server.requests.single.body, {'Played': true, 'PlayCount': 3, 'PlaybackPositionTicks': 0});
    });

    test('undo of a series brings back what had been watched of it', () async {
      final (sut, server, _) = newSut({
        'GET /Items': newPage([
          {'Id': 'season', 'Type': 'Season', 'UserData': <String, Object?>{}},
          {
            'Id': 'e1',
            'Type': 'Episode',
            'UserData': {'Played': true},
          },
          {'Id': 'e2', 'Type': 'Episode', 'UserData': <String, Object?>{}},
        ]),
        'POST /UserPlayedItems/series': <String, Object?>{},
        'DELETE /UserPlayedItems/e2': <String, Object?>{},
      });
      const series = BaseItemDto({'Id': 'series', 'Type': 'Series', 'UserData': <String, Object?>{}});

      final result = await sut.setPlayed([series], isPlayed: true, work: work);
      expect(server.changes, ['POST /UserPlayedItems/series']);
      expect(server.to('/Items').single.uri.queryParameters, containsPair('parentId', 'series'));
      server.requests.clear();
      await result.undo!();

      expect(server.changes, ['DELETE /UserPlayedItems/e2']);
    });

    test('leaves a series alone when nobody can say what was watched of it', () async {
      final (sut, server, _) = newSut({'GET /Items': 500, 'POST /UserPlayedItems/series': <String, Object?>{}});
      const series = BaseItemDto({'Id': 'series', 'Type': 'Series'});

      final result = await sut.setPlayed([series], isPlayed: true, work: work);

      expect(server.changes, isEmpty);
      expect(read(result), ('series', true, false));
    });

    test('goes on after one that fails, and says which are left', () async {
      final (sut, _, _) = newSut({
        for (final id in ['a', 'c']) 'POST /UserPlayedItems/$id': <String, Object?>{},
        'POST /UserPlayedItems/b': 403,
      });

      final result = await sut.setPlayed([newFilm('a'), newFilm('b'), newFilm('c')], isPlayed: true, work: work);

      expect(read(result), ('b', true, true));
      expect(work.done.value, 2);
      expect(result.failure, isA<RequestRejected>());
    });

    test('asks for no more once the server is lost', () async {
      final titles = [for (var i = 0; i < batchLanes * 3; i++) newFilm('f$i')];
      final (sut, server, _) = newSut({
        for (final title in titles) 'POST /UserPlayedItems/${title.id}': const ServerUnreachable(''),
      });

      final result = await sut.setPlayed(titles, isPlayed: true, work: work);

      expect(server.requests, hasLength(batchLanes));
      expect((result.left.length, result.undo), (titles.length, null));
      expect(result.failure, isA<ServerUnreachable>());
    });

    test('a few at a time, and none more once it is stopped', () async {
      final titles = [for (var i = 0; i < batchLanes * 3; i++) newFilm('f$i')];
      final held = Completer<Object?>();
      final (sut, server, _) = newSut({for (final title in titles) 'POST /UserPlayedItems/${title.id}': held});

      final marking = sut.setPlayed(titles, isPlayed: true, work: work);
      await pumpEventQueue();
      expect(server.requests, hasLength(batchLanes));
      work.stop();
      held.complete(<String, Object?>{});
      final result = await marking;

      expect(server.requests, hasLength(batchLanes));
      expect((result.left.length, result.failure, work.done.value), (batchLanes * 2, null, batchLanes));
      expect(result.undo, isNotNull);
    });

    test('undo says what went wrong', () async {
      final (sut, _, _) = newSut({'POST /UserPlayedItems/a': <String, Object?>{}, 'DELETE /UserPlayedItems/a': 500});
      final result = await sut.setPlayed([newFilm('a')], isPlayed: true, work: work);

      await expectLater(result.undo!(), throwsA(isA<RequestRejected>()));
    });
  });

  test('setFavorite and its undo change only those that were otherwise', () async {
    final (sut, server, _) = newSut({
      'POST /UserFavoriteItems/a': <String, Object?>{},
      'DELETE /UserFavoriteItems/a': <String, Object?>{},
    });
    final titles = [
      newFilm('a'),
      newFilm('b', data: {'IsFavorite': true}),
    ];

    final result = await sut.setFavorite(titles, isFavorite: true, work: work);
    await result.undo!();

    expect(server.changes, ['POST /UserFavoriteItems/a', 'DELETE /UserFavoriteItems/a']);
  });

  test('delete cannot be undone, and tells lists', () async {
    final (sut, server, library) = newSut({'DELETE /Items/a': 204, 'DELETE /Items/b': 403});

    final result = await sut.delete([newFilm('a'), newFilm('b')], work: work);

    expect(server.changes, unorderedEquals(['DELETE /Items/a', 'DELETE /Items/b']));
    expect(read(result), ('b', true, false));
    expect(library.revision.value, 1);
  });

  test('refresh asks for each', () async {
    final (sut, server, _) = newSut({'POST /Items/a/Refresh': 204, 'POST /Items/b/Refresh': 204});

    await sut.refresh([newFilm('a'), newFilm('b')], RefreshKind.missing, work: work);

    expect(server.requests.map((request) => request.uri.queryParameters['metadataRefreshMode']), [
      'FullRefresh',
      'FullRefresh',
    ]);
  });

  test('joinVersions names all of them in one request', () async {
    final (sut, server, library) = newSut({'POST /Videos/MergeVersions': 204});

    await sut.joinVersions([newFilm('a'), newFilm('b')]);

    expect(server.requests.single.uri.queryParametersAll['ids'], ['a', 'b']);
    expect(library.revision.value, 1);
  });

  test('findRights asks about no more at once than an address holds', () async {
    final titles = [for (var i = 0; i < idsPerRequest + 1; i++) newFilm('f$i')];
    final (sut, server, _) = newSut({
      'GET /Items': (ApiRequest request) => newPage([
        for (final id in request.uri.queryParametersAll['ids']!) {'Id': id, 'CanDelete': true},
      ]),
    });

    final known = await sut.findRights(titles);

    expect((known.length, known.every((title) => title.canDelete!)), (titles.length, true));
    expect(server.requests, hasLength(2));
    expect(server.requests.first.uri.queryParametersAll['fields'], ['CanDelete', 'CanDownload']);
  });

  test('findRights keeps the order they were chosen in, and leaves out what is gone', () async {
    final (sut, _, _) = newSut({
      'GET /Items': newPage([
        {'Id': 'a'},
        {'Id': 'b'},
      ]),
    });

    final known = await sut.findRights([newFilm('b'), newFilm('gone'), newFilm('a')]);

    expect(known.map((title) => title.id), ['b', 'a']);
  });

  group('addToPlaylist', () {
    Map<String, Object?> newPlaylist(List<String> before, List<String> after) => {
      'GET /Playlists/p': Sequence([
        {'ItemIds': before},
        {'ItemIds': after},
      ]),
      'POST /Playlists/p/Items': 204,
      'DELETE /Playlists/p/Items': 204,
    };

    test('undo takes out what came in, which are the songs of an album', () async {
      final (sut, server, _) = newSut(newPlaylist(['x'], ['x', 's1', 's2']));

      final result = await sut.addToPlaylist('p', [newFilm('album')]);
      await result.undo!();

      expect(server.to('/Playlists/p/Items').map((request) => request.uri.queryParametersAll), [
        containsPair('ids', ['album']),
        containsPair('entryIds', ['s1', 's2']),
      ]);
    });

    for (final (what, after) in [
      ('one was in it already', ['x', 'a', 'x']),
      ('one is in it twice', ['x', 'a', 'a']),
      ('nothing came in', ['x']),
    ]) {
      test('has no undo when $what', () async {
        final (sut, _, _) = newSut(newPlaylist(['x'], after));

        expect((await sut.addToPlaylist('p', [newFilm('a')])).undo, isNull);
      });
    }
  });

  group('addToCollection', () {
    test('adds and takes out only those that were not in it', () async {
      final (sut, server, _) = newSut({
        'GET /Items': newPage([
          {'Id': 'a'},
        ]),
        'POST /Collections/c/Items': 204,
        'DELETE /Collections/c/Items': 204,
      });

      final result = await sut.addToCollection('c', [newFilm('a'), newFilm('b')]);
      await result.undo!();

      expect(server.to('/Collections/c/Items').map((request) => (request.method, request.uri.queryParameters['ids'])), [
        ('POST', 'b'),
        ('DELETE', 'b'),
      ]);
    });

    test('has nothing to undo when all were in it', () async {
      final (sut, server, _) = newSut({
        'GET /Items': newPage([
          {'Id': 'a'},
        ]),
      });

      expect((await sut.addToCollection('c', [newFilm('a')])).undo, isNull);
      expect(server.changes, isEmpty);
    });
  });
}
