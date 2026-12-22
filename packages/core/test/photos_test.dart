import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

PagedList<BaseItemDto> newList(int total) => PagedList(
  pageSize: 10,
  load: (start, limit) async => (
    items: [
      for (var i = start; i < min(total, start + limit); i++) BaseItemDto({'Id': 'p$i'}),
    ],
    total: total,
  ),
);

/// Answers like the server, with folders in front and one page at a time.
Object? answerItems(ApiRequest request, int photos) {
  final query = request.uri.queryParameters;
  final start = int.parse(query['startIndex'] ?? '0');
  final end = min(photos, start + int.parse(query['limit'] ?? '$photos'));
  return {
    'Items': [
      for (var i = start; i < end; i++) {'Id': 'p$i', 'Type': 'Photo'},
    ],
    'TotalRecordCount': photos,
  };
}

void main() {
  group('PhotoReel', () {
    Future<PhotoReel> newSut({int total = 100, int start = 0}) async {
      final sut = PhotoReel(newList(total), start: start, random: Random(1));
      await sut.ensure();
      return sut;
    }

    test('walks through the list and stops at its ends', () async {
      final sut = await newSut(total: 3, start: 1);

      expect(sut.current?.id, 'p1');
      sut.move(1);
      expect(sut.current?.id, 'p2');
      sut.move(1);
      expect(sut.position.value, 2);
      sut.move(-9);
      expect(sut.current?.id, 'p0');
      expect(sut.at(-1), isNull);
      expect(sut.at(3), isNull);
    });

    test('loads the pages around the picture shown', () async {
      final sut = await newSut(start: 49);
      await sut.ensureBeside();

      expect((sut.at(48)?.id, sut.at(49)?.id, sut.at(50)?.id), ('p48', 'p49', 'p50'));
      expect(sut.at(70), isNull);
    });

    test('shows every picture once when shuffled, beginning with the one on screen', () async {
      final sut = await newSut(start: 42);

      sut.shuffle();
      final shown = [sut.index];
      while (sut.position.value + 1 < sut.total) {
        sut.move(1);
        shown.add(sut.index);
      }

      expect(shown.first, 42);
      expect(shown.toSet(), hasLength(100));
      expect(shown, isNot([...shown]..sort()));
    });

    test('goes back to the order of the list at the same picture', () async {
      final sut = await newSut(start: 42)
        ..shuffle()
        ..move(5);
      final shown = sut.index;

      sut.unshuffle();

      expect(sut.isShuffled, isFalse);
      expect(sut.position.value, shown);
    });

    test('starts over at the end, in a new order when shuffled', () async {
      final sut = await newSut(total: 20, start: 19);
      sut.advance();
      expect(sut.position.value, 0);

      sut.shuffle();
      final first = [for (var i = 0; i < 20; i++, sut.advance()) sut.index];
      final second = [for (var i = 0; i < 20; i++, sut.advance()) sut.index];

      expect(second.toSet(), hasLength(20));
      expect(second, isNot(first));
      expect(second.first, isNot(first.last));
    });

    test('asks again for what failed when someone gets there', () async {
      var isAway = true;
      final list = newList(100);
      final sut = PhotoReel(
        PagedList(
          pageSize: 10,
          load: (start, limit) async {
            if (start == 10 && isAway) {
              throw const ServerUnreachable('');
            }
            await list.ensure(start);
            return (items: [for (var i = start; i < start + limit; i++) list[i]!], total: 100);
          },
        ),
        start: 9,
      );
      await sut.ensure();
      await sut.ensureBeside();
      expect(await sut.getNext(), isNull);

      isAway = false;
      expect((await sut.getNext())?.id, 'p10');
      isAway = true;
      sut
        ..items.refresh()
        ..move(1);
      await sut.ensure();
      isAway = false;
      await sut.ensure();

      expect(sut.current?.id, 'p10');
      expect(sut.items.failure, isNull);
    });

    test('knows what comes next, also after the last picture', () async {
      final sut = await newSut(total: 20, start: 18);
      expect((await sut.getNext())?.id, 'p19');
      sut.advance();
      expect((await sut.getNext())?.id, 'p0');

      sut.shuffle();
      for (var i = 0; i < 45; i++) {
        final next = await sut.getNext();
        sut.advance();
        await sut.ensure();
        expect(sut.current?.id, next!.id);
      }
    });

    test('steps back when the last pictures were deleted, but keeps its place while the server is away', () async {
      final deleted = await newSut(total: 5, start: 9);
      expect(deleted.position.value, 4);

      final offline = PhotoReel(PagedList(pageSize: 10, load: (_, _) => throw const ServerUnreachable('')), start: 9);
      await offline.ensure();
      expect(offline.position.value, 9);
    });

    test('has nowhere to go with one picture, or none', () async {
      for (final total in [0, 1]) {
        final sut = await newSut(total: total)
          ..advance()
          ..move(1)
          ..shuffle()
          ..advance();

        expect(sut.position.value, 0);
      }
    });
  });

  group('CameraFacts', () {
    for (final (name, make, model, camera) in [
      ('both', 'Fujifilm', 'X-T5', 'Fujifilm X-T5'),
      ('a model with the maker in it', 'Canon', 'Canon EOS R5', 'Canon EOS R5'),
      ('the model alone', null, 'Pixel 9', 'Pixel 9'),
      ('nothing', ' ', null, null),
    ]) {
      test('names the camera from $name', () {
        expect(BaseItemDto({'CameraMake': ?make, 'CameraModel': ?model}).camera, camera);
      });
    }

    for (final (json, exposure) in <(Map<String, Object?>, String?)>[
      (
        {'ExposureTime': 0.004, 'Aperture': 4.97, 'IsoSpeedRating': 400, 'FocalLength': 35.0},
        '1/250 s   f/5.6   ISO 400   35 mm',
      ),
      ({'ExposureTime': 2.5, 'Aperture': 2.0}, '2.5 s   f/2'),
      ({'ExposureTime': 0.0}, null),
      ({}, null),
    ]) {
      test('writes $exposure', () => expect(BaseItemDto(json).exposure, exposure));
    }

    test('writes size and place, when they are known', () {
      const known = BaseItemDto({'Width': 4000, 'Height': 3000, 'Latitude': 63.38333, 'Longitude': -19.05});

      expect((known.pictureSize, known.place), ('4000 × 3000', '63.3833° N, 19.0500° W'));
      expect((const BaseItemDto({'Width': 0}).pictureSize, const BaseItemDto({'Latitude': 1}).place), (null, null));
    });

    test('knows when a picture was taken by the clock of the camera, wherever this device is', () {
      DateTime? taken(String date) => BaseItemDto({'PremiereDate': date}).takenAt;

      expect(taken('2025-07-01T14:21:00.0000000Z'), DateTime(2025, 7, 1, 14, 21));
      expect(taken('0001-01-01T00:00:00.0000000Z'), isNull);
      expect(const BaseItemDto({}).takenAt, isNull);
    });
  });

  group('Photos', () {
    late FakeServer server;
    late MemoryStore store;

    Photos newSut({int photos = 100}) {
      store = MemoryStore();
      server = FakeServer();
      server.answers['GET /Items'] = () => answerItems(server.requests.last, photos);
      final client = server.client();
      return Photos(
        client: client,
        library: Library(client: client, logger: MemoryLogger()),
        preferences: PhotoPreferences(store, 'me'),
      );
    }

    BaseItemDto photo(int number, {String? parentId = 'folder'}) =>
        BaseItemDto({'Id': 'p$number', 'Type': 'Photo', 'ParentId': ?parentId});

    test('lists what is in a folder in the order this person likes', () async {
      final sut = newSut();
      sut.preferences.order.value = PhotoOrder.newest;

      final query = sut.query(parentId: 'folder', isFavoritesOnly: true);

      expect((query.sort, query.order, query.isRecursive), (ItemSort.released, SortOrder.descending, false));
      expect(query.filters, {ItemFilter.isFavorite});
    });

    test('starts at the picture that was chosen, without looking for it', () async {
      final sut = newSut();

      final reel = await sut.reelAt(photo(70), list: sut.query(parentId: 'folder'), guess: 70);

      expect(reel.current?.id, 'p70');
      expect(server.requests, hasLength(1));
      expect(server.requests.single.uri.queryParametersAll['includeItemTypes'], ['Photo', 'Video']);
    });

    test('finds the picture behind the folders of a list', () async {
      final sut = newSut(photos: 5000);

      final reel = await sut.reelAt(photo(3000), list: sut.query(parentId: 'folder'), guess: 3012);
      await reel.ensure();

      expect((reel.position.value, reel.current?.id), (3000, 'p3000'));
      expect(server.requests.where((request) => request.uri.queryParameters['enableImages'] == 'false'), hasLength(1));
    });

    test('finds a picture that was opened on its own in its folder', () async {
      final sut = newSut(photos: 2000);

      final reel = await sut.reelAround(photo(1700));

      expect(reel.position.value, 1700);
      expect(server.requests.first.uri.queryParameters['parentId'], 'folder');
    });

    test('asks which folder a picture is in when its list left that out', () async {
      final sut = newSut();
      server.answers['GET /Items/p30'] = {'Id': 'p30', 'Type': 'Photo', 'ParentId': 'folder'};

      final reel = await sut.reelAround(photo(30, parentId: null));

      expect((reel.position.value, reel.total), (30, 100));
    });

    test('shows a picture alone when its folder does not have it, or is not known', () async {
      final sut = newSut();
      server.answers['GET /Items/p3'] = {'Id': 'p3', 'Type': 'Photo'};

      for (final item in [photo(999), photo(3, parentId: null)]) {
        final reel = await sut.reelAround(item);
        await reel.ensure();

        expect((reel.total, reel.current?.id), (1, item.id));
      }
    });

    test('looks through folders inside for a slideshow', () async {
      final sut = newSut();

      final albums = sut.query(parentId: 'library', kinds: [BaseItemKind.photoAlbum]);

      final reel = await sut.reelOf(albums);
      await reel.ensure();

      final query = server.requests.first.uri.queryParametersAll;
      expect(query['recursive'], ['true']);
      expect(query['includeItemTypes'], ['Photo', 'Video']);
      expect((reel.isShuffled, reel.position.value), (false, 0));
    });

    for (final (hasFolders, order, sort) in [
      (false, PhotoOrder.name, 'SortName'),
      (true, PhotoOrder.name, 'ProductionYear'),
      (true, PhotoOrder.added, 'DateCreated'),
    ]) {
      test('shows ${hasFolders ? 'several folders' : 'one folder'} by $sort when the order is ${order.name}', () async {
        final sut = newSut();
        sut.preferences.order.value = order;

        await (await sut.reelOf(sut.query(parentId: 'library'), hasFolders: hasFolders)).ensure();

        expect(server.requests.first.uri.queryParametersAll['sortBy']?.first, sort);
      });
    }

    test('says so when there is no list to shuffle', () async {
      final sut = newSut();
      server.answers['GET /Items'] = const ServerUnreachable('');

      await expectLater(
        sut.reelOf(sut.query(parentId: 'library'), isShuffled: true),
        throwsA(isA<ServerUnreachable>()),
      );
    });

    test('begins a shuffled slideshow anywhere', () async {
      final sut = newSut();

      final starts = {
        for (var i = 0; i < 8; i++) (await sut.reelOf(sut.query(parentId: 'library'), isShuffled: true)).index,
      };

      expect(starts.length, greaterThan(1));
    });

    test('plays the videos of a list, or any of them', () async {
      final sut = newSut(photos: 3);

      expect(await sut.getVideos(sut.query(parentId: 'folder')), hasLength(3));
      await sut.getVideos(sut.query(parentId: 'folder'), isShuffled: true);

      final queries = server.requests.map((request) => request.uri.queryParameters);
      expect(queries.map((query) => query['sortBy']), ['SortName', 'Random']);
      expect(queries.map((query) => query['includeItemTypes']), ['Video', 'Video']);
    });
  });
}
