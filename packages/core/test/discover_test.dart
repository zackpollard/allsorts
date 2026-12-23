import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'requests_test.dart' show newCard, newContext, newPage, newRequest, newTitle;
import 'seerr_recordings.dart';
import 'seerr_server.dart';

const _count = 'GET /api/v1/request/count';
const _own = 'GET /api/v1/user/2/requests';
const _all = 'GET /api/v1/request';
const _rows = 'GET /api/v1/settings/discover';
const _trending = 'GET /api/v1/discover/trending';

Map<String, Object?> newEntries(List<Map<String, Object?>> requests) => {
  'pageInfo': {'results': requests.length},
  'results': requests,
};

Map<String, Object?> newRow(int type, {int? id, bool isOn = true, String? title, String? data}) => {
  'id': id ?? type,
  'type': type,
  'enabled': isOn,
  'title': title,
  'data': data,
};

void main() {
  late DateTime now;
  setUp(() => now = DateTime.utc(2026, 12, 22));

  /// For someone who decides, unless told otherwise.
  ({SeerrServer server, Discover sut, Requests requests, SeerrConnection connection}) newDiscover(
    Map<String, Object?> answers, {
    int permissions = 16 | 32,
  }) {
    final (:server, sut: requests, :connection, :logger) = newContext({
      _rows: [newRow(4), newRow(5)],
      _count: const {'pending': 0},
      _own: newEntries(const []),
      _all: newEntries(const []),
      _trending: newPage([newCard(1)]),
      'GET /api/v1/discover/movies': newPage([newCard(2)]),
      for (var number = 1; number <= 30; number++) 'GET /api/v1/movie/$number': newTitle(number),
      ...answers,
    }, permissions: permissions);
    final sut = Discover(connection: connection, requests: requests, now: () => now, logger: logger);
    return (server: server, sut: sut, requests: requests, connection: connection);
  }

  List<ShelfKind>? kindsOf(Discover sut) => sut.shelves.visible.value?.map((shelf) => shelf.kind).toList();

  Shelf rowOf(Discover sut, ShelfKind kind) => sut.shelves.visible.value!.firstWhere((shelf) => shelf.kind == kind);

  List<String?> namesIn(Discover sut, ShelfKind kind) => [
    for (final item in rowOf(sut, kind).items.value ?? const <BaseItemDto>[]) item.name,
  ];

  group('the rows', () {
    test('are those whoever runs the service set up, in their order', () async {
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _rows: [
          newRow(9),
          newRow(5, isOn: false),
          newRow(1),
          newRow(17, id: 20, title: 'Christmas', data: 'christmas'),
          newRow(6),
          newRow(4),
        ],
        'GET /api/v1/genres/movie': recorded('genres-of-films'),
      });

      await sut.load();
      await pumpEventQueue();

      expect(kindsOf(sut), [ShelfKind.popularSeries, ShelfKind.outsideRow, ShelfKind.filmGenres, ShelfKind.trending]);
      expect(rowOf(sut, ShelfKind.outsideRow).name, 'Christmas');
    });

    test('load once someone gets there, apart from names to choose from', () async {
      final (:server, :sut, requests: _, connection: _) = newDiscover({
        _rows: [newRow(4), newRow(6)],
        'GET /api/v1/genres/movie': recorded('genres-of-films'),
      });

      await sut.load();
      await pumpEventQueue();

      expect(server.asked, contains('GET /genres/movie'));
      expect(server.asked, isNot(contains('GET /discover/trending')));
    });

    test('are asked for in one trip, together with all that stands above them', () async {
      final (:server, :sut, :requests, connection: _) = newDiscover({
        _count: const {'pending': 1},
        _all: newEntries([newRequest(4, asker: 3)]),
        _own: newEntries([newRequest(5, number: 8)]),
      });
      await requests.countWaiting();
      final held = Completer<Object?>();
      server.answers[_rows] = held;
      server.requests.clear();

      final loading = sut.load();
      await pumpEventQueue();
      expect(server.asked.toSet(), {
        'GET /auth/me',
        'GET /settings/discover',
        'GET /request/count',
        'GET /user/2/requests',
        'GET /backdrops',
        // It is known already that something waits.
        'GET /request',
        'GET /movie/9',
      });

      held.complete([newRow(4)]);
      await loading;
      await Future.wait([for (final shelf in sut.shelves.visible.value!) shelf.ensure()]);
      expect(kindsOf(sut), [ShelfKind.waitingRequests, ShelfKind.ownRequests, ShelfKind.trending]);
      expect(namesIn(sut, ShelfKind.waitingRequests), ['Title 9']);
      expect(namesIn(sut, ShelfKind.ownRequests), ['Title 8']);
      for (final list in ['GET /request', 'GET /user/2/requests']) {
        expect(server.asked.where((call) => call == list), hasLength(1), reason: list);
      }
    });

    test('wait for the genres above them, and nothing else does', () async {
      final held = Completer<Object?>();
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _rows: [newRow(4), newRow(6), newRow(5)],
        'GET /api/v1/genres/movie': held,
      });

      await sut.load();
      expect(kindsOf(sut), [ShelfKind.trending]);

      held.complete(recorded('genres-of-films').body);
      await pumpEventQueue();
      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.filmGenres, ShelfKind.popularFilms]);
    });

    test('come without genres that cannot be had', () async {
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _rows: [newRow(6), newRow(4)],
        'GET /api/v1/genres/movie': 500,
      });

      await sut.load();
      await pumpEventQueue();

      expect(kindsOf(sut), [ShelfKind.trending]);
    });

    test('fail when nobody answers, and come the next time', () async {
      final (:server, :sut, requests: _, connection: _) = newDiscover({_rows: const ServerUnreachable('')});

      await expectLater(sut.load(), throwsA(isA<SeerrUnreachable>()));
      server.answers[_rows] = [newRow(4)];
      await sut.load();

      expect(kindsOf(sut), [ShelfKind.trending]);
    });

    test('have what waits among them when they come after a failure', () async {
      final answers = {
        _count: const {'pending': 1},
        _all: newEntries([newRequest(4, asker: 3)]),
      };
      final (:server, :sut, :requests, connection: _) = newDiscover(answers);
      await requests.countWaiting();
      for (final path in [_rows, _all]) {
        server.answers[path] = const ServerUnreachable('');
      }
      await expectLater(sut.load(), throwsA(isA<SeerrUnreachable>()));

      server.answers.addAll({
        ...answers,
        _rows: [newRow(4)],
      });
      await sut.load();
      await rowOf(sut, ShelfKind.waitingRequests).ensure();
      await pumpEventQueue();

      expect(namesIn(sut, ShelfKind.waitingRequests), ['Title 9']);
    });

    test('go with the connection', () async {
      final (server: _, :sut, requests: _, :connection) = newDiscover(const {});
      await sut.load();

      await connection.disconnect();

      expect(kindsOf(sut), isEmpty);
    });

    test('that come after the connection has gone are not shown', () async {
      final held = Completer<Object?>();
      final (server: _, :sut, requests: _, :connection) = newDiscover({_rows: held});
      final loading = sut.load();
      await pumpEventQueue();

      await connection.disconnect();
      held.complete([newRow(4)]);
      await loading.then((_) {}, onError: (_) {});

      expect(kindsOf(sut) ?? const [], isEmpty);
    });

    test('are still there on coming back, and renewed behind it only when they are old', () async {
      final (:server, :sut, requests: _, connection: _) = newDiscover(const {});
      await sut.load();
      await rowOf(sut, ShelfKind.trending).ensure();
      server
        ..requests.clear()
        ..answers[_rows] = [newRow(5), newRow(4)];

      now = now.add(discoverLife - const Duration(seconds: 1));
      await sut.load();
      await pumpEventQueue();
      expect(server.asked, {'GET /user/2/requests', 'GET /request/count'});
      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);

      now = now.add(const Duration(seconds: 1));
      await sut.load();
      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);
      await pumpEventQueue();
      expect(kindsOf(sut), [ShelfKind.popularFilms, ShelfKind.trending]);
      expect(server.asked, contains('GET /discover/trending'));
      expect(server.asked, isNot(contains('GET /discover/movies')));
    });

    test('stay as they are when renewing them fails', () async {
      final (:server, :sut, requests: _, connection: _) = newDiscover(const {});
      await sut.load();
      server.answers[_rows] = const ServerUnreachable('');

      now = now.add(discoverLife);
      await sut.load();
      await pumpEventQueue();

      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);
    });
  });

  group('what waits for approval', () {
    test('comes first, for those who decide, while there is something', () async {
      final (:server, :sut, :requests, connection: _) = newDiscover({
        _count: const {'pending': 1},
        _all: newEntries([newRequest(4, asker: 3)]),
      });
      await sut.load();
      await rowOf(sut, ShelfKind.waitingRequests).ensure();
      await pumpEventQueue();

      expect(kindsOf(sut)!.first, ShelfKind.waitingRequests);
      expect(namesIn(sut, ShelfKind.waitingRequests), ['Title 9']);
      final card = rowOf(sut, ShelfKind.waitingRequests).items.value!.single;
      expect(sut.waitingFor(card)!.request.id, 4);
      expect(sut.ownFor(card), isNull);

      server.answers[_count] = const {'pending': 0};
      await requests.countWaiting();
      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);
    });

    test('is not there for anyone else', () async {
      final (:server, :sut, requests: _, connection: _) = newDiscover({
        _count: const {'pending': 1},
      }, permissions: 32);

      await sut.load();

      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);
      expect(server.asked, isNot(contains('GET /request')));
    });

    test('comes and goes with the right to decide', () async {
      final (:server, :sut, requests: _, :connection) = newDiscover({
        _count: const {'pending': 1},
        _all: newEntries([newRequest(4, asker: 3)]),
      }, permissions: 32);
      await connection.refreshPerson();

      server.me = {...server.me, 'permissions': 16 | 32};
      await sut.load();
      expect(kindsOf(sut)!.first, ShelfKind.waitingRequests);

      server.me = {...server.me, 'permissions': 32};
      now = now.add(discoverLife);
      await sut.load();
      await pumpEventQueue();
      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);
    });

    test('goes at once when it is decided, however long the next list takes', () async {
      final held = Completer<Object?>();
      final (:server, :sut, :requests, connection: _) = newDiscover({
        _count: Sequence([
          const {'pending': 2},
          const {'pending': 1},
        ]),
        _all: newEntries([newRequest(4, asker: 3), newRequest(5, asker: 3, number: 8)]),
        'POST /api/v1/request/4/approve': recorded('approve'),
      });
      await sut.load();
      await rowOf(sut, ShelfKind.waitingRequests).ensure();
      server.answers[_all] = held;
      final card = rowOf(sut, ShelfKind.waitingRequests).items.value!.first;

      await requests.decide(sut.waitingFor(card)!, isApproved: true);
      await pumpEventQueue();
      expect(namesIn(sut, ShelfKind.waitingRequests), ['Title 8']);

      // Written down before the decision.
      held.complete(newEntries([newRequest(4, asker: 3), newRequest(5, asker: 3, number: 8)]));
      await pumpEventQueue();
      expect(namesIn(sut, ShelfKind.waitingRequests), ['Title 8']);
    });

    test('is there at once in the list of all of it, and asked for again behind it', () async {
      final held = Completer<Object?>();
      final (:server, :sut, requests: _, connection: _) = newDiscover({
        _count: const {'pending': 1},
        _all: newEntries([newRequest(4, asker: 3)]),
      });
      await sut.load();
      await rowOf(sut, ShelfKind.waitingRequests).ensure();
      server.answers[_all] = held;

      final list = sut.openList(RequestFilter.waiting);
      expect((list.total, list[0]!.request.id), (1, 4));

      final asked = list.ensure(0);
      held.complete(newEntries([newRequest(5, asker: 3), newRequest(4, asker: 3)]));
      await asked;
      expect((list.total, list[0]!.request.id), (2, 5));
      expect(sut.openList(RequestFilter.all).total, isNull);
    });

    test('is there before the names of its titles, which follow one by one', () async {
      final held = Completer<Object?>();
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _count: const {'pending': 2},
        _all: newEntries([newRequest(5, asker: 3), newRequest(4, asker: 3, number: 8)]),
        'GET /api/v1/movie/9': held,
      });
      await sut.load();
      await rowOf(sut, ShelfKind.waitingRequests).ensure();
      await pumpEventQueue();

      expect(namesIn(sut, ShelfKind.waitingRequests), [null, 'Title 8']);
      final card = rowOf(sut, ShelfKind.waitingRequests).items.value!.first;
      expect(sut.waitingFor(card)!.request.id, 5);

      held.complete(newTitle(9));
      await pumpEventQueue();
      expect(namesIn(sut, ShelfKind.waitingRequests), ['Title 9', 'Title 8']);
    });

    test('asks again for a name that could not be had when the row loads anew', () async {
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _count: const {'pending': 1},
        _all: newEntries([newRequest(5, asker: 3)]),
        'GET /api/v1/movie/9': Sequence([500, newTitle(9)]),
      });
      await sut.load();
      await rowOf(sut, ShelfKind.waitingRequests).ensure();
      await pumpEventQueue();
      expect(namesIn(sut, ShelfKind.waitingRequests), [null]);

      await sut.reloadRequests();
      await pumpEventQueue();

      expect(namesIn(sut, ShelfKind.waitingRequests), ['Title 9']);
    });

    test('has one card for each title', () async {
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _count: const {'pending': 2},
        _all: newEntries([newRequest(5, asker: 3), newRequest(4, asker: 4)]),
      });
      await sut.load();
      await rowOf(sut, ShelfKind.waitingRequests).ensure();

      final card = rowOf(sut, ShelfKind.waitingRequests).items.value!.single;
      expect(sut.waitingFor(card)!.request.id, 5);
    });
  });

  group('what they asked for', () {
    Map<String, Object?> changed(Map<String, Object?> request, DateTime at) => {...request, 'updatedAt': '$at'};

    test('has first what someone looks for, and what is only news for a while', () async {
      final (recent, old) = (now.subtract(const Duration(days: 13)), now.subtract(const Duration(days: 15)));
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _own: newEntries([
          newRequest(9, number: 1),
          changed(newRequest(8, number: 2, status: 3), recent),
          changed(newRequest(7, number: 3, status: 3), old),
          newRequest(6, number: 4, status: 2),
          changed(newRequest(5, number: 5, status: 5), recent),
          changed(newRequest(4, number: 6, status: 5), old),
          newRequest(3, number: 7, status: 4),
          newRequest(2, number: 8),
        ]),
      });
      await sut.load();
      await rowOf(sut, ShelfKind.ownRequests).ensure();
      await pumpEventQueue();

      expect(kindsOf(sut)!.first, ShelfKind.ownRequests);
      expect(namesIn(sut, ShelfKind.ownRequests), [
        for (final number in const [5, 4, 1, 8, 2, 7]) 'Title $number',
      ]);
    });

    test('is not there while there is only what is over long since', () async {
      final (server: _, :sut, requests: _, connection: _) = newDiscover({
        _own: newEntries([changed(newRequest(4, status: 5), now.subtract(const Duration(days: 15)))]),
      });

      await sut.load();

      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);
    });

    test('comes with the first request, and goes with the last', () async {
      final (:server, :sut, :requests, connection: _) = newDiscover({'DELETE /api/v1/request/4': recorded('withdraw')});
      await sut.load();
      final title = await requests.getTitle(BaseItemDto.of(id: 'tmdb-film-9', type: BaseItemKind.movie));

      server
        ..answers['POST /api/v1/request'] = ApiResponse(201, newRequest(4))
        ..answers[_own] = newEntries([newRequest(4)]);
      await requests.ask(title, is4k: false);
      await pumpEventQueue();
      expect(kindsOf(sut)!.first, ShelfKind.ownRequests);

      await rowOf(sut, ShelfKind.ownRequests).ensure();
      final card = rowOf(sut, ShelfKind.ownRequests).items.value!.single;
      server.answers[_own] = newEntries(const []);
      await requests.withdraw(sut.ownFor(card)!.request);
      await pumpEventQueue();
      expect(kindsOf(sut), [ShelfKind.trending, ShelfKind.popularFilms]);
    });

    test('tells when only the standing of a request changed, which is not in its card', () async {
      final (:server, :sut, requests: _, connection: _) = newDiscover({
        _own: newEntries([newRequest(4)]),
      });
      await sut.load();
      final row = rowOf(sut, ShelfKind.ownRequests);
      await row.ensure();
      await pumpEventQueue();
      final card = row.items.value!.single;
      final standings = [sut.ownFor(card)!.standing];
      row.items.listen((_) => standings.add(sut.ownFor(card)!.standing));
      server.answers[_own] = newEntries([newRequest(4, status: 2)]);

      await sut.reloadRequests();

      expect(standings, [Standing.waiting, Standing.approved]);
    });

    test('stays as it was when nobody answers', () async {
      final (:server, :sut, requests: _, connection: _) = newDiscover({
        _own: newEntries([newRequest(4)]),
      });
      await sut.load();
      await rowOf(sut, ShelfKind.ownRequests).ensure();
      server.answers[_own] = const ServerUnreachable('');

      await sut.reloadRequests();

      expect(namesIn(sut, ShelfKind.ownRequests), ['Title 9']);
    });

    test('is not asked for before anyone was there', () async {
      final (:server, sut: _, :requests, connection: _) = newDiscover(const {});

      requests.acts.value++;
      await pumpEventQueue();

      expect(server.asked, isNot(contains('GET /user/2/requests')));
    });
  });
}
