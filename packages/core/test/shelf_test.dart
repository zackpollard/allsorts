import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

BaseItemDto newItem(String id) => BaseItemDto({'Id': id});

void main() {
  Shelf newShelf(
    String id,
    Future<List<BaseItemDto>> Function() load, {
    ShelfKind kind = ShelfKind.nextUp,
    BaseItemDto? view,
    bool isLazy = false,
  }) => Shelf(id: id, kind: kind, view: view, isLazy: isLazy, load: load, logger: MemoryLogger());

  Shelf filled(String id) => newShelf(id, () async => [newItem(id)]);

  List<String>? shown(Shelves shelves) => shelves.visible.value?.map((shelf) => shelf.id).toList();

  group('Shelf', () {
    test('keeps what it has when loading again fails', () async {
      var isDown = false;
      final sut = newShelf('a', () async => isDown ? throw const ServerUnreachable('') : [newItem('1')]);
      await sut.ensure();
      isDown = true;

      await sut.load();

      expect(sut.items.value, hasLength(1));
      expect(sut.failure.value, isA<ServerUnreachable>());
    });

    test('says what kind of row failed, and not what someone searched for', () async {
      final logger = MemoryLogger();
      final sut = Shelf(
        id: 'outside my secret',
        kind: ShelfKind.notInLibrary,
        load: () async => throw const ServerUnreachable('503 for /search'),
        logger: logger,
      );

      await sut.load();

      expect(logger.errors, ['Shelf notInLibrary failed Server unreachable: 503 for /search']);
    });

    test('ignores an answer to an earlier question', () async {
      final answers = [Completer<List<BaseItemDto>>(), Completer<List<BaseItemDto>>()];
      var asked = 0;
      final sut = newShelf('a', () => answers[asked++].future);
      final loading = [sut.load(), sut.load()];

      answers[1].complete([newItem('new')]);
      answers[0].complete([newItem('old')]);
      await Future.wait(loading);

      expect(sut.items.value?.single.id, 'new');
    });

    test('is not asked for again while that is on its way', () async {
      final answers = [Completer<List<BaseItemDto>>(), Completer<List<BaseItemDto>>()];
      var asked = 0;
      final sut = newShelf('a', () => answers[asked++].future);
      final first = sut.ensure();
      answers[0].completeError(const ServerUnreachable(''));
      await first;

      final again = [sut.retry(), sut.retry()];
      answers[1].complete([newItem('1')]);
      await Future.wait(again);

      expect(asked, 2);
      expect(sut.items.value, hasLength(1));
    });

    test('loads once, however often it comes into view', () async {
      var loads = 0;
      final sut = newShelf('a', () async => [newItem('${++loads}')]);

      await Future.wait([sut.ensure(), sut.ensure()]);
      await sut.ensure();

      expect(loads, 1);
    });

    for (final (name, next, isTold) in [
      (
        'says the same',
        {
          'Id': '1',
          'Name': null,
          'UserData': {'PlayCount': 1},
          'Genres': ['a', 'b'],
        },
        false,
      ),
      (
        'has another title',
        {
          'Id': '1',
          'Name': 'x',
          'UserData': {'PlayCount': 1},
          'Genres': ['a', 'b'],
        },
        true,
      ),
      (
        'has other marks',
        {
          'Id': '1',
          'Name': null,
          'UserData': {'PlayCount': 2},
          'Genres': ['a', 'b'],
        },
        true,
      ),
      (
        'has fewer of something',
        {
          'Id': '1',
          'Name': null,
          'UserData': {'PlayCount': 1},
          'Genres': ['a'],
        },
        true,
      ),
      (
        'has something new in the place of nothing',
        {
          'Id': '1',
          'Year': 2,
          'UserData': {'PlayCount': 1},
          'Genres': ['a', 'b'],
        },
        true,
      ),
    ]) {
      test('${isTold ? 'shows' : 'does not build its cards again for'} an answer that $name', () async {
        final answers = [
          {
            'Id': '1',
            'Name': null,
            'UserData': {'PlayCount': 1},
            'Genres': ['a', 'b'],
          },
          next,
        ];
        var asked = 0;
        final sut = newShelf('a', () async => [BaseItemDto(answers[asked++])]);
        await sut.ensure();
        var told = 0;
        sut.items.listen((_) => told++);

        await sut.load();

        expect(told, isTold ? 1 : 0);
        expect(sut.items.value!.single.json, next);
      });
    }

    test('shows titles in another order, more of them and fewer of them', () async {
      final answers = [
        [newItem('1'), newItem('2')],
        [newItem('2'), newItem('1')],
        [newItem('2'), newItem('1'), newItem('3')],
        [newItem('2')],
      ];
      var asked = 0;
      final sut = newShelf('a', () async => answers[asked++]);

      for (final answer in answers) {
        await sut.load();
        expect(sut.items.value, answer);
      }
    });

    test('takes its message away when the same comes again after a failure', () async {
      var isDown = false;
      final sut = newShelf('a', () async => isDown ? throw const ServerUnreachable('') : [newItem('1')]);
      await sut.ensure();
      isDown = true;
      await sut.load();
      isDown = false;

      await sut.load();

      expect(sut.failure.value, isNull);
    });

    const films = BaseItemDto({'Id': 'films'});
    for (final (kind, change, isConcerned, reason) in [
      (ShelfKind.nextUp, const LibraryChange.marked({'other'}), true, 'anything watched can bring a next episode'),
      (ShelfKind.latest, const LibraryChange.marked({'other'}), false, 'nothing in it was marked'),
      (ShelfKind.latest, const LibraryChange.marked({'1'}), true, 'something in it was marked'),
      (ShelfKind.latest, const LibraryChange.content({'films'}), true, 'its library changed'),
      (ShelfKind.latest, const LibraryChange.content({'series'}), false, 'another library changed'),
      (ShelfKind.genre, const LibraryChange.content({'films'}), false, 'its films stay as they were picked'),
      (ShelfKind.libraries, const LibraryChange.anything(), false, 'the libraries come from elsewhere'),
      (ShelfKind.onNow, const LibraryChange.marked({'other'}), false, 'programmes go by the clock'),
      (ShelfKind.onNow, const LibraryChange.anything(), true, 'nobody knows how long the line was down'),
    ]) {
      test('${kind.name} ${isConcerned ? 'loads' : 'stays'} because $reason', () async {
        var loads = 0;
        final sut = newShelf('a', kind: kind, view: films, () async {
          loads++;
          return [newItem('1')];
        });
        await sut.ensure();

        await sut.refresh(change);

        expect(loads, isConcerned ? 2 : 1);
      });
    }

    test('of what is elsewhere has nothing to do with the library', () async {
      var loads = 0;
      final sut = newShelf('a', kind: ShelfKind.notInLibrary, () async {
        loads++;
        return [newItem('tmdb-film-1')];
      });
      await sut.ensure();

      await sut.refresh(const LibraryChange.anything());

      expect(loads, 1);
    });

    test('has nothing to renew before anyone got there', () async {
      var loads = 0;
      final sut = newShelf('a', isLazy: true, () async {
        loads++;
        return const [];
      });

      await sut.refresh(const LibraryChange.anything());

      expect(loads, 0);
    });
  });

  group('what leads all rows', () {
    const films = BaseItemDto({'Id': 'films', 'CollectionType': 'movies'});
    const series = BaseItemDto({'Id': 'series', 'CollectionType': 'tvshows'});
    Shelf rowOf(ShelfKind kind, {List<String> ids = const [], BaseItemDto? view}) =>
        newShelf('${kind.name} ${view?.id}', () async => [...ids.map(newItem)], kind: kind, view: view);

    Future<ShelfLead?> find(List<Shelf> rows) async {
      final sut = Shelves()..show(rows);
      await sut.ensure();
      return sut.lead.value;
    }

    test('is what was begun, wherever its row is', () async {
      for (final kind in [ShelfKind.continueWatching, ShelfKind.keepWatching]) {
        final begun = rowOf(kind, ids: ['a', 'b']);
        final lead = await find([
          rowOf(ShelfKind.nextUp, ids: ['c']),
          begun,
        ]);

        expect((lead?.shelf, lead?.item?.id), (begun, 'a'));
      }
    });

    test('is the next episode, and after that the newest film', () async {
      final [begun, next, newSeries, newFilms] = [
        rowOf(ShelfKind.continueWatching),
        rowOf(ShelfKind.nextUp, ids: ['c']),
        rowOf(ShelfKind.latest, ids: ['d'], view: series),
        rowOf(ShelfKind.latest, ids: ['e'], view: films),
      ];

      expect((await find([begun, newSeries, newFilms, next]))?.item?.id, 'c');
      expect((await find([begun, newSeries, newFilms]))?.item?.id, 'e');
      expect(await find([begun, newSeries]), (shelf: null, item: null));
      expect(await find(const []), (shelf: null, item: null));
    });

    test('is not known before everything that would come first has answered', () async {
      final slow = Completer<List<BaseItemDto>>();
      final sut = Shelves();
      expect(sut.lead.value, isNull);
      final next = rowOf(ShelfKind.nextUp, ids: ['c']);
      sut.show([next, newShelf('slow', () => slow.future, kind: ShelfKind.continueWatching)]);
      await next.ensure();
      expect(sut.lead.value, isNull);

      slow.complete(const []);
      await sut.ensure();

      expect(sut.lead.value?.item?.id, 'c');
    });
  });

  group('Shelves', () {
    test('leaves out rows that are empty or fail', () async {
      final sut = Shelves()
        ..show([
          newShelf('empty', () async => const []),
          filled('a'),
          newShelf('broken', () async => throw const ServerUnreachable('')),
          filled('b'),
        ]);
      expect(sut.visible.value, isNull);

      await pumpEventQueue();

      expect(shown(sut), ['a', 'b']);
      expect(sut.failure, isNull);
    });

    test('says that there is nothing also while it looks again', () async {
      final sut = Shelves()..show([newShelf('a', () async => [])]);
      await pumpEventQueue();
      final seen = [shown(sut)];
      sut.visible.listen((_) => seen.add(shown(sut)));

      await sut.load();

      expect(seen, everyElement(isEmpty));
    });

    test('shows a row only once those above it are there', () async {
      final slow = Completer<List<BaseItemDto>>();
      final sut = Shelves()..show([filled('a'), newShelf('slow', () => slow.future), filled('b')]);

      await pumpEventQueue();
      expect(shown(sut), ['a']);
      slow.complete([newItem('1')]);
      await pumpEventQueue();

      expect(shown(sut), ['a', 'slow', 'b']);
    });

    test('says when it is about what came last', () async {
      final answers = [Completer<List<BaseItemDto>>(), Completer<List<BaseItemDto>>()];
      var answered = 0;
      final sut = Shelves()..show([filled('old')]);
      await sut.answer;

      sut.show([newShelf('empty', () => answers[0].future), newShelf('new', () => answers[1].future)]);
      unawaited(sut.answer.then((_) => answered++));
      answers[0].complete(const []);
      await pumpEventQueue();
      expect(shown(sut), ['old']);
      expect(answered, 0);

      answers[1].complete([newItem('1')]);
      await pumpEventQueue();
      expect(shown(sut), ['new']);
      expect(answered, 1);
    });

    test('has an answer also when nothing could be loaded', () async {
      final sut = Shelves()..show([newShelf('a', () async => throw const ServerUnreachable(''))]);

      await sut.answer;

      expect(sut.failure, isA<ServerUnreachable>());
    });

    test('asks again only for what could not be reached', () async {
      final asked = <String>[];
      Shelf newFailing(String id, {Exception? failure, bool isLazy = false}) => newShelf(id, isLazy: isLazy, () async {
        final isFirst = !asked.contains(id);
        asked.add(id);
        return isFirst && failure != null ? throw failure : [newItem(id)];
      });
      final lazy = newFailing('lazy', failure: const ServerUnreachable(''), isLazy: true);
      final sut = Shelves()
        ..show([
          newFailing('down', failure: const ServerUnreachable('')),
          newFailing('fine'),
          newFailing('refused', failure: const RequestRejected(500, '')),
          lazy,
        ]);
      await pumpEventQueue();
      await sut.retry();
      expect(asked, ['down', 'fine', 'refused', 'down']);

      await lazy.ensure();
      expect(lazy.items.value, isNull);
      await sut.retry();
      await sut.retry();

      expect(asked.skip(4), ['lazy', 'lazy']);
      expect(shown(sut), ['down', 'fine', 'lazy']);
    });

    test('says why when nothing could be loaded', () async {
      final sut = Shelves()..show([newShelf('a', () async => throw const ServerUnreachable(''))]);

      await pumpEventQueue();

      expect(sut.visible.value, isEmpty);
      expect(sut.failure, isA<ServerUnreachable>());
    });

    test('says it once when a lazy row could not be loaded either, and shows them all later', () async {
      var isDown = true;
      Future<List<BaseItemDto>> load() async => isDown ? throw const ServerUnreachable('') : [newItem('1')];
      final lazy = newShelf('lazy', load, isLazy: true);
      final sut = Shelves()..show([newShelf('a', load), lazy]);
      await pumpEventQueue();
      expect(shown(sut), ['lazy']);

      await lazy.ensure();
      expect(sut.visible.value, isEmpty);
      expect(sut.failure, isA<ServerUnreachable>());

      isDown = false;
      await sut.load();
      expect(shown(sut), ['a', 'lazy']);
      expect(sut.failure, isNull);
    });

    test('renews only the rows someone has been at', () async {
      final asked = <String>[];
      Shelf counted(String id, {bool isLazy = false}) => newShelf(id, () async {
        asked.add(id);
        return [newItem(id)];
      }, isLazy: isLazy);
      final sut = Shelves()..show([counted('a'), counted('b', isLazy: true), counted('c', isLazy: true)]);
      await pumpEventQueue();
      await sut.visible.value![1].ensure();
      asked.clear();

      await sut.renew();

      expect(asked, ['a', 'b']);
    });

    test('stay when loading all of them again fails', () async {
      var isDown = false;
      Future<List<BaseItemDto>> load() async => isDown ? throw const ServerUnreachable('') : [newItem('1')];
      final sut = Shelves()..show([newShelf('a', load), newShelf('b', load), newShelf('c', load, isLazy: true)]);
      await pumpEventQueue();
      expect(sut.outage, isNull);

      isDown = true;
      await sut.renew();

      expect(shown(sut), ['a', 'b', 'c']);
      expect(sut.failure, isNull);
      expect(sut.outage, isA<ServerUnreachable>());
    });

    test('knows of no outage when one row got its answer', () async {
      final sut = Shelves()
        ..show([
          newShelf('a', () async => [newItem('1')]),
          newShelf('b', () async => throw const ServerUnreachable('')),
        ]);
      await pumpEventQueue();

      expect(sut.outage, isNull);
    });

    test('shows nothing rather than waiting when there are no rows', () {
      final sut = Shelves()..show(const []);

      expect(sut.visible.value, isEmpty);
    });

    test('keeps rows that were there already, and what they hold', () async {
      final a = filled('a');
      final sut = Shelves()..show([a, filled('b')]);
      await pumpEventQueue();

      sut.show([filled('c'), filled('a')]);
      await pumpEventQueue();

      expect(shown(sut), ['c', 'a']);
      expect(sut.visible.value!.last, same(a));
    });

    test('a row comes back when it has something again', () async {
      var items = <BaseItemDto>[];
      final sut = Shelves()..show([newShelf('a', () async => items), filled('b')]);
      await pumpEventQueue();
      expect(shown(sut), ['b']);

      items = [newItem('1')];
      await sut.refresh(const LibraryChange.marked({'other'}));

      expect(shown(sut), ['a', 'b']);
    });

    test('catches up once with all changes that were noted, where they could show', () async {
      final loads = <String>[];
      Shelf newCounted(String library) => newShelf(library, kind: ShelfKind.latest, view: newItem(library), () async {
        loads.add(library);
        return [newItem('of $library')];
      });
      final sut = Shelves()..show([newCounted('films'), newCounted('series'), newCounted('music')]);
      await pumpEventQueue();
      loads.clear();

      sut
        ..note(const LibraryChange.content({'films'}))
        ..note(const LibraryChange.marked({'of series'}))
        ..note(const LibraryChange.content({'films'}));
      expect(loads, isEmpty);
      await sut.catchUp();
      expect(loads, ['films', 'series']);

      await sut.catchUp();
      expect(loads, hasLength(2));
    });

    test('loads rows of a kind again, also empty ones', () async {
      final loads = <String>[];
      Shelf newCounted(String id, ShelfKind kind) => newShelf(id, kind: kind, () async {
        loads.add(id);
        return const [];
      });
      final sut = Shelves()..show([newCounted('a', ShelfKind.recordings), newCounted('b', ShelfKind.nextUp)]);
      await pumpEventQueue();

      await sut.reload(const {ShelfKind.recordings});

      expect(loads, ['a', 'b', 'a']);
    });

    test('loads rows again when a programme in them is over', () async {
      final loads = <String>[];
      Shelf newCounted(String id, ShelfKind kind, String end) => newShelf(id, kind: kind, () async {
        loads.add(id);
        return [
          BaseItemDto({'Id': id, 'EndDate': end}),
        ];
      });
      final sut = Shelves()
        ..show([
          newCounted('over', ShelfKind.programmes, '2026-05-01T12:00:00Z'),
          newCounted('on', ShelfKind.programmes, '2026-05-01T13:00:00Z'),
          newCounted('film', ShelfKind.recorded, '2026-05-01T12:00:00Z'),
        ]);
      await pumpEventQueue();
      loads.clear();

      await sut.renewProgrammes(DateTime.utc(2026, 5, 1, 12, 30));

      expect(loads, ['over']);
    });

    test('lazy rows take their place without loading', () async {
      var loads = 0;
      final lazy = newShelf('a', isLazy: true, () async {
        loads++;
        return const [];
      });

      final sut = Shelves()..show([lazy]);
      await pumpEventQueue();

      expect(shown(sut), ['a']);
      expect(loads, 0);
    });
  });

  group('LibraryChange', () {
    test('reads what the server says about marks', () {
      final sut = LibraryChange.fromMarks(const {
        'UserDataList': [
          {'ItemId': '1111-22'},
        ],
      });

      expect(sut.isAbout([newItem('111122')]), isTrue);
      expect(sut.isAbout([newItem('3')]), isFalse);
      expect(sut.isContent, isFalse);
    });

    group('is about a series', () {
      BaseItemDto newSeries(String key, {String type = 'Series'}) => BaseItemDto({
        'Id': 's1',
        'Type': type,
        'UserData': {'Key': key},
      });
      for (final (reason, series, isConcerned) in [
        ('when one of its episodes was marked', newSeries('77'), true),
        ('when it is the season of one', newSeries('77001', type: 'Season'), true),
        ('but not when it was one of another', newSeries('7'), false),
        ('but not when it is no series', newSeries('77', type: 'Movie'), false),
      ]) {
        test(reason, () {
          final sut = LibraryChange.fromMarks(const {
            'UserDataList': [
              {'ItemId': 'e1', 'Key': '77001002'},
            ],
          });

          expect(sut.isAbout([series]), isConcerned);
        });
      }
    });

    test('reads which libraries changed, or takes it to be any', () {
      const films = BaseItemDto({'Id': 'films'});
      final named = LibraryChange.fromContent(const {
        'CollectionFolders': ['series'],
      });

      expect((named.isIn(films), named.isContent, named.isAbout([films])), (false, true, false));
      expect(LibraryChange.fromContent(const {'CollectionFolders': <Object>[]}).isIn(films), isTrue);
    });

    test('adds up', () {
      final sut = const LibraryChange.marked({'1'}) + const LibraryChange.content({'films'});

      expect(sut.isAbout([newItem('1')]), isTrue);
      expect(sut.isAbout([newItem('2')]), isFalse);
      expect(sut.isIn(const BaseItemDto({'Id': 'films'})), isTrue);
      expect((sut + const LibraryChange.anything()).isAnything, isTrue);
    });
  });
}
