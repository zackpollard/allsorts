import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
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
    /// What someone who sees [ids] without the hidden ones, which start with `h`, is left with.
    Future<List<String>> after(List<String> ids, Future<void> Function(Playlists sut) change) async {
      final playlist = _ServerPlaylist(ids);
      final (sut, _, library) = newSut(playlist.answers);
      await change(sut);
      expect(library.revision.value, 1);
      return playlist.ids;
    }

    test('removes an entry that is in the list once', () async {
      expect(await after(['a', 'h', 'b', 'c'], (sut) => sut.remove('p1', itemId: 'b', index: 1)), ['a', 'h', 'c']);
    });

    // The server would take both.
    test('removes only one of two that are the same', () async {
      expect(await after(['b', 'a', 'b', 'c'], (sut) => sut.remove('p1', itemId: 'b', index: 2)), ['b', 'a', 'c']);
    });

    test('leaves the hidden entries of others where they are', () async {
      const ids = ['h1', 'h2', 'b', 'a', 'h3', 'b', 'c'];

      expect(await after(ids, (sut) => sut.remove('p1', itemId: 'b', index: 2)), ['h1', 'h2', 'b', 'a', 'h3', 'c']);
      expect(await after(ids, (sut) => sut.remove('p1', itemId: 'b', index: 0)), ['h1', 'h2', 'a', 'h3', 'b', 'c']);
      expect(await after(ids, (sut) => sut.move('p1', itemId: 'b', from: 2, to: 1)), [
        'h1',
        'h2',
        'b',
        'b',
        'a',
        'h3',
        'c',
      ]);
    });

    // The server would put it behind the first of the two.
    test('puts an entry behind the second of two that are the same', () async {
      final order = await after(['x', 'a', 'b', 'x', 'c', 'd'], (sut) => sut.move('p1', itemId: 'd', from: 5, to: 4));

      expect(order, ['x', 'a', 'b', 'x', 'd', 'c']);
    });

    test('moves whatever wherever, and loses nothing', () async {
      const lists = [
        ['a', 'b', 'c', 'd'],
        ['a', 'b', 'a', 'c', 'a'],
        ['h1', 'a', 'h2', 'h3', 'b', 'c', 'h4', 'h5'],
        ['a', 'h1', 'b', 'h2', 'h3', 'c'],
        ['h1', 'a', 'h2', 'b', 'h2', 'a', 'c', 'h3', 'b'],
      ];
      for (final ids in lists) {
        final seen = [...ids.where(_isSeen)];
        for (var from = 0; from < seen.length; from++) {
          for (var to = 0; to < seen.length; to++) {
            if (from == to) {
              continue;
            }

            final order = await after(ids, (sut) => sut.move('p1', itemId: seen[from], from: from, to: to));

            final wanted = [...seen];
            wanted.insert(to, wanted.removeAt(from));
            expect(order.where(_isSeen), wanted, reason: '$from to $to in $ids');
            expect(order.where((id) => !_isSeen(id)), ids.where((id) => !_isSeen(id)));
          }
        }
      }
    });

    test('leaves it to the server when that can do it', () async {
      final (sut, server, _) = newSut(_ServerPlaylist(['a', 'b', 'c']).answers);

      await sut.move('p1', itemId: 'b', from: 1, to: 0);

      expect(server.changes, ['POST /Playlists/p1/Items/b/Move/0']);
    });

    test('finds an entry again when someone else changed the list', () async {
      expect(await after(['a', 'b', 'c', 'b'], (sut) => sut.remove('p1', itemId: 'b', index: 4)), ['a', 'b', 'c']);
      expect(await after(['a', 'b'], (sut) => sut.move('p1', itemId: 'gone', from: 2, to: 0)), ['a', 'b']);
      expect(await after(['a', 'b'], (sut) => sut.move('p1', itemId: 'a', from: 0, to: 5)), ['b', 'a']);
    });

    // The playlist would be gone for this person before anything is put back.
    test('keeps both copies of the only title someone sees', () async {
      final playlist = _ServerPlaylist(['b', 'h', 'b']);
      final (sut, server, _) = newSut(playlist.answers);

      await expectLater(sut.remove('p1', itemId: 'b', index: 1), throwsA(isA<RequestRejected>()));

      expect(server.changes, isEmpty);
    });

    test('puts back what it took out once the server can be reached again', () async {
      final playlist = _ServerPlaylist(['b', 'h', 'a', 'b']);
      final answers = playlist.answers;
      final timers = HeldTimers();
      await timers.run(() async {
        final (sut, server, _) = newSut({...answers, 'POST /Playlists/p1/Items': const ServerUnreachable('')});
        final removal = sut.remove('p1', itemId: 'b', index: 2);
        await timers.elapse(Duration.zero);
        expect(playlist.ids, ['h', 'a']);

        server.answers['POST /Playlists/p1/Items'] = answers['POST /Playlists/p1/Items'];
        await timers.elapse(reconnectDelays.first);
        await removal;
      });

      expect(playlist.ids, ['b', 'h', 'a']);
    });

    test('looks again when only half of a change was made', () async {
      final playlist = _ServerPlaylist(['b', 'h', 'a', 'b']);
      final (sut, _, library) = newSut({...playlist.answers, 'POST /Playlists/p1/Items': 500});

      await expectLater(sut.remove('p1', itemId: 'b', index: 2), throwsA(isA<RequestRejected>()));

      expect(library.revision.value, 1);
    });
  });
}

bool _isSeen(String id) => !id.startsWith('h');

/// Playlist `p1` as the server changes it for someone who may not see what starts with `h`.
class _ServerPlaylist {
  _ServerPlaylist(List<String> ids) : ids = [...ids];

  final List<String> ids;

  List<String> get _seen => [...ids.where(_isSeen)];

  Map<String, Object?> get answers => {
    'GET /Playlists/p1': () => {'ItemIds': ids},
    'GET /Playlists/p1/Items': (ApiRequest request) => {
      'Items': [
        for (final id in _seen.take(int.parse(request.uri.queryParameters['limit'] ?? '1000'))) {'Id': id},
      ],
      'TotalRecordCount': _seen.length,
    },
    'DELETE /Playlists/p1/Items': (ApiRequest request) =>
        ids.removeWhere(request.uri.queryParametersAll['entryIds']!.contains),
    'POST /Playlists/p1/Items': (ApiRequest request) =>
        ids.insertAll(int.parse(request.uri.queryParameters['position']!), request.uri.queryParametersAll['ids']!),
    for (final id in {...ids})
      for (var index = 0; index <= ids.length; index++)
        'POST /Playlists/p1/Items/$id/Move/$index': () => _move(id, index),
  };

  /// As in PlaylistManager.MoveItemAsync.
  void _move(String id, int index) {
    if (_seen.indexOf(id) == index) {
      return;
    }

    final neighbour = ids.indexOf(_seen[index == 0 ? 0 : index - 1]);
    ids.remove(id);
    if (index >= ids.length) {
      ids.add(id);
    } else {
      ids.insert(index > 0 ? neighbour + 1 : (neighbour > 0 ? neighbour - 1 : 0), id);
    }
  }
}
