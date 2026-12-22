import 'dart:async';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

(Playlists, FakeServer, Library) newSut(Map<String, Object?> answers) {
  final server = FakeServer(answers);
  final client = server.client();
  final library = Library(client: client, logger: MemoryLogger());
  return (Playlists(client: client, library: library, userId: 'me'), server, library);
}

Object? bodyOf(FakeServer server, String path) => server.to(path).last.body;

void main() {
  group('getEditable', () {
    test('leaves out playlists that can only be watched', () async {
      final (sut, _, _) = newSut({
        'GET /Items': {
          'Items': [
            {'Id': 'mine'},
            {'Id': 'theirs'},
            {'Id': 'shown'},
          ],
        },
        'GET /Playlists/mine/Users/me': {'UserId': 'me', 'CanEdit': true},
        'GET /Playlists/theirs/Users/me': 404,
        'GET /Playlists/shown/Users/me': {'UserId': 'me', 'CanEdit': false},
      });

      expect((await sut.getEditable()).map((playlist) => playlist.id), ['mine']);
    });

    test('asks about a few at a time, and keeps their order', () async {
      final ids = [for (var i = 0; i < playlistRequestLimit + 5; i++) 'p$i'];
      final first = Completer<Object?>();
      final (sut, server, _) = newSut({
        'GET /Items': {
          'Items': [
            for (final id in ids) {'Id': id},
          ],
        },
        for (final id in ids) 'GET /Playlists/$id/Users/me': {'CanEdit': true},
        'GET /Playlists/p0/Users/me': first,
      });

      final editable = sut.getEditable();
      await pumpEventQueue();
      expect(server.requests, hasLength(1 + playlistRequestLimit));
      first.complete({'CanEdit': true});

      expect((await editable).map((playlist) => playlist.id), ids);
    });
  });

  group('getAccess', () {
    const mayEdit = {
      'GET /Playlists/p1/Users/me': {'UserId': 'me', 'CanEdit': true},
      'GET /Playlists/p1': {
        'OpenAccess': true,
        'Shares': [
          {'UserId': 'ann', 'CanEdit': true},
          {'UserId': 'ben', 'CanEdit': false},
        ],
      },
    };

    test('knows the owner, who else sees it, and what they may do', () async {
      final (sut, _, _) = newSut({...mayEdit, 'GET /Playlists/p1/Users': const <Object?>[]});

      final access = await sut.getAccess('p1');

      expect((access.canEdit, access.isOwner, access.isPublic), (true, true, true));
      expect(['ann', 'ben', 'cat'].map(access.rightOf), [PlaylistRight.edit, PlaylistRight.view, PlaylistRight.none]);
    });

    test('tells someone it is shared with from the owner', () async {
      final (sut, _, _) = newSut({...mayEdit, 'GET /Playlists/p1/Users': 403});

      final access = await sut.getAccess('p1');

      expect((access.canEdit, access.isOwner), (true, false));
    });

    test('allows nothing to someone who only sees it', () async {
      final (sut, server, _) = newSut({'GET /Playlists/p1/Users/me': 404});

      final access = await sut.getAccess('p1');

      expect((access.canEdit, access.isOwner), (false, false));
      expect(server.requests, hasLength(1));
    });
  });

  test('create makes a private playlist and tells lists to reload', () async {
    final (sut, server, library) = newSut({
      'POST /Playlists': {'Id': 'p2'},
    });

    expect(await sut.create('Sunday', itemIds: ['m1']), 'p2');
    expect(bodyOf(server, '/Playlists'), {
      'Name': 'Sunday',
      'Ids': ['m1'],
      'UserId': 'me',
      'IsPublic': false,
    });
    expect(library.revision.value, 1);
  });

  group('share', () {
    Map<String, Object?> newAnswers() => {
      'GET /Playlists/p1': {
        'Shares': [
          {'UserId': 'ann', 'CanEdit': true},
          {'UserId': 'ben', 'CanEdit': false},
        ],
      },
      'POST /Playlists/p1': 204,
    };

    test('changes one person and keeps the others', () async {
      final (sut, server, _) = newSut(newAnswers());

      await sut.share('p1', userId: 'ben', right: PlaylistRight.edit);

      expect(bodyOf(server, '/Playlists/p1'), {
        'Users': [
          {'UserId': 'ann', 'CanEdit': true},
          {'UserId': 'ben', 'CanEdit': true},
        ],
      });
    });

    test('takes the right away again', () async {
      final (sut, server, _) = newSut(newAnswers());

      await sut.share('p1', userId: 'ann', right: PlaylistRight.none);

      expect(bodyOf(server, '/Playlists/p1'), {
        'Users': [
          {'UserId': 'ben', 'CanEdit': false},
        ],
      });
    });
  });

  group('changing entries', () {
    Map<String, Object?> newAnswers(List<String> ids) => {
      'GET /Playlists/p1': {'ItemIds': ids},
      'POST /Playlists/p1': 204,
      'POST /Playlists/p1/Items/b/Move/0': 204,
      'DELETE /Playlists/p1/Items': 204,
    };

    test('moves an entry that is in the list once', () async {
      final (sut, server, library) = newSut(newAnswers(['a', 'b', 'c']));

      await sut.move('p1', itemId: 'b', from: 1, to: 0);

      expect(server.to('/Playlists/p1/Items/b/Move/0'), hasLength(1));
      expect(library.revision.value, 1);
    });

    test('removes an entry that is in the list once', () async {
      final (sut, server, _) = newSut(newAnswers(['a', 'b', 'c']));

      await sut.remove('p1', itemId: 'b', index: 1);

      expect(server.to('/Playlists/p1/Items').single.uri.queryParametersAll['entryIds'], ['b']);
    });

    // The server would take the first one, or both.
    test('moves the right one of two that are the same', () async {
      final (sut, server, _) = newSut(newAnswers(['b', 'a', 'b', 'c']));

      await sut.move('p1', itemId: 'b', from: 2, to: 3);

      expect(bodyOf(server, '/Playlists/p1'), {
        'Ids': ['b', 'a', 'c', 'b'],
      });
    });

    test('removes only one of two that are the same', () async {
      final (sut, server, _) = newSut(newAnswers(['b', 'a', 'b', 'c']));

      await sut.remove('p1', itemId: 'b', index: 2);

      expect(bodyOf(server, '/Playlists/p1'), {
        'Ids': ['b', 'a', 'c'],
      });
      expect(server.to('/Playlists/p1/Items'), isEmpty);
    });

    test('finds an entry that hidden ones have pushed down', () async {
      final (sut, server, _) = newSut(newAnswers(['b', 'hidden', 'hidden', 'b']));

      await sut.remove('p1', itemId: 'b', index: 1);

      expect(bodyOf(server, '/Playlists/p1'), {
        'Ids': ['b', 'hidden', 'hidden'],
      });
    });
  });
}
