import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

(Collections, FakeServer, Library) newSut(Map<String, Object?> answers) {
  final server = FakeServer(answers);
  final client = server.client();
  final library = Library(client: client, logger: MemoryLogger());
  return (Collections(client: client, library: library), server, library);
}

Map<String, Object?> newPage(List<Map<String, Object?>> items) => {'Items': items, 'TotalRecordCount': items.length};

void main() {
  group('getContents', () {
    test('groups by kind and keeps the order the server gave', () async {
      final (sut, server, _) = newSut({
        'GET /Items': newPage(const [
          {'Id': 's1', 'Type': 'Series'},
          {'Id': 'm2', 'Type': 'Movie'},
          {'Id': 'photo', 'Type': 'Photo'},
          {'Id': 'm1', 'Type': 'Movie'},
          {'Id': 'folder', 'Type': 'Folder'},
        ]),
      });

      final contents = await sut.getContents('c1');

      expect(contents.list, isNull);
      expect(contents.groups.map((group) => (group.kind, group.items.map((item) => item.id).join(' '))), [
        (BaseItemKind.movie, 'm2 m1'),
        (BaseItemKind.series, 's1'),
        (null, 'photo folder'),
      ]);
      expect(server.requests.single.uri.queryParameters, isNot(contains('sortBy')));
    });

    test('is one list when everything is of one kind', () async {
      final (sut, _, _) = newSut({
        'GET /Items': newPage(const [
          {'Id': 'm2', 'Type': 'Movie'},
          {'Id': 'm1', 'Type': 'Movie'},
        ]),
      });

      final contents = await sut.getContents('c1');

      expect(contents.groups, isEmpty);
      expect((contents.list!.total, contents.list![0]?.id, contents.list![1]?.id), (2, 'm2', 'm1'));
    });

    test('is one list, loaded in pages, when there is too much to group', () async {
      final (sut, server, _) = newSut({
        'GET /Items': const {
          'Items': [
            <String, Object?>{'Id': 'm1', 'Type': 'Movie'},
            <String, Object?>{'Id': 's1', 'Type': 'Series'},
          ],
          'TotalRecordCount': 9000,
        },
      });

      final contents = await sut.getContents('c1');

      expect((contents.list!.total, contents.list![1]?.id), (9000, 's1'));
      expect(server.requests.last.uri.queryParameters, containsPair('limit', '60'));
    });

    test('is empty when nothing is in it', () async {
      final (sut, _, _) = newSut({'GET /Items': newPage(const [])});

      final contents = await sut.getContents('c1');

      expect(contents.groups, isEmpty);
      expect(contents.list, isNull);
    });
  });

  group('getContaining', () {
    test('asks about each version, and names a collection once', () async {
      final (sut, _, _) = newSut({
        'GET /Items/m1/Collections': newPage(const [
          {'Id': 'c1'},
          {'Id': 'c2'},
        ]),
        'GET /Items/m1-4k/Collections': newPage(const [
          {'Id': 'c1'},
        ]),
        'GET /Items/m1-old/Collections': 404,
      });
      const film = BaseItemDto({
        'Id': 'm1',
        'MediaSources': [
          {'Id': 'm1-4k'},
          {'Id': 'm1'},
          {'Id': 'm1-old'},
        ],
      });

      expect((await sut.getContaining(film)).map((collection) => collection.id), ['c1', 'c2']);
    });
  });

  test('create locks the new collection and tells lists to reload', () async {
    final (sut, server, library) = newSut({
      'POST /Collections': {'Id': 'c3'},
    });

    expect(await sut.create('Winter', itemIds: ['m1']), 'c3');
    expect(server.requests.single.uri.queryParametersAll, {
      'name': ['Winter'],
      'ids': ['m1'],
      'isLocked': ['true'],
    });
    expect(library.revision.value, 1);
  });

  test('create puts no more into its address than fits there, and the rest in afterwards', () async {
    final (sut, server, library) = newSut({
      'POST /Collections': {'Id': 'c3'},
      'POST /Collections/c3/Items': 204,
    });
    final ids = [for (var i = 0; i < idsPerRequest + 2; i++) 'm$i'];

    await sut.create('Winter', itemIds: ids);

    expect(server.requests.map((request) => request.uri.queryParametersAll['ids']!.length), [idsPerRequest, 2]);
    expect(library.revision.value, 1);
  });

  test('a change the server turns down does not reload lists', () async {
    final (sut, _, library) = newSut({'DELETE /Collections/c1/Items': 403});

    await expectLater(sut.remove('c1', ['m1']), throwsA(isA<RequestRejected>()));

    expect(library.revision.value, 0);
  });
}
