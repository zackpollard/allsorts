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

      await sut.reelOf(sut.query(parentId: 'library'), isRecursive: true).ensure();

      expect(server.requests.first.uri.queryParameters['recursive'], 'true');
    });
  });
}
