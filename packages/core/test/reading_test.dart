import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'archives.dart';
import 'fakes.dart';

const reports = {
  'POST /Sessions/Playing': 204,
  'POST /Sessions/Playing/Progress': 204,
  'POST /Sessions/Playing/Stopped': 204,
  'POST /UserItems/b1/UserData': <String, Object?>{},
};

BaseItemDto newBook({
  String path = '/books/one.epub',
  int? runtime = textBookTicks,
  int position = 0,
  Map<String, Object?> extra = const {},
}) => BaseItemDto({
  'Id': 'b1',
  'Type': 'Book',
  'Path': path,
  'RunTimeTicks': ?runtime,
  'UserData': {'PlaybackPositionTicks': position},
  ...extra,
});

/// What was sent, as (last part of the address, position).
List<(String, Object?)> sent(FakeServer server) => [
  for (final request in server.requests)
    (
      request.uri.path.split('/').last,
      switch (request.body) {
        final Map<String, Object?> body => body['PositionTicks'] ?? body['PlaybackPositionTicks'],
        _ => null,
      },
    ),
];

void main() {
  group('ReadingFacts', () {
    for (final (name, item, progress) in [
      ('a text halfway', newBook(position: 5000000), 0.5),
      ('a text that was not started', newBook(), null),
      ('a comic on its third page of four', newBook(path: 'a.cbz', runtime: 40000, position: 20000), 0.5),
      ('a comic on a server that does not count pages', newBook(path: 'a.cbz', position: 20000), null),
      ('a book of unknown length', newBook(runtime: null, position: 20000), null),
      ('a place past the end', newBook(runtime: 100, position: 20000), 1.0),
    ]) {
      test('knows the progress of $name', () => expect(item.progress, progress));
    }

    test('reads places the way they are kept', () {
      expect(newBook(position: 25000000).textProgress, 1);
      expect(newBook(position: 2500000).textProgress, 0.25);
      expect(newBook(position: pageTicks(7)).page, 7);
      expect(newBook().isStarted, isFalse);
      expect(newBook(position: 1).isStarted, isTrue);
    });

    test('knows files by how their name ends', () {
      expect(newBook(path: '/a.b/One.EPUB').fileExtension, 'epub');
      expect(newBook(path: '/a/One.CbZ').isDrawn, isTrue);
      expect(const BaseItemDto({}).fileExtension, '');
    });

    test('names the authors and nobody else', () {
      final item = newBook(
        extra: {
          'People': [
            {'Name': 'Ann', 'Type': 'Author'},
            {'Name': 'Bob', 'Type': 'Illustrator'},
            {'Name': 'Cid', 'Type': 'Writer'},
          ],
        },
      );

      expect(item.authors, ['Ann', 'Cid']);
    });
  });

  group('ReadingReport', () {
    late FakeServer server;
    late MemoryLogger logger;
    late DateTime now;
    late bool isPlayerBusy;
    late int closed;

    ReadingReport newSut({BaseItemDto? item, Map<String, Object?> answers = reports}) {
      server = FakeServer(answers);
      logger = MemoryLogger();
      now = DateTime(2026);
      isPlayerBusy = false;
      closed = 0;
      return ReadingReport(
        client: server.client(),
        logger: logger,
        item: item ?? newBook(),
        isPlayerBusy: () => isPlayerBusy,
        onClosed: () => closed++,
        now: () => now,
      );
    }

    test('starts, moves and stops, always paused so that the server does not count on', () async {
      final sut = newSut()..moveTo(10);
      await pumpEventQueue();
      sut.moveTo(20);
      await pumpEventQueue();
      await sut.close();

      expect(sent(server), [('Playing', 10), ('Progress', 10), ('Progress', 20), ('Stopped', 20)]);
      for (final request in server.requests.take(3)) {
        expect((request.body! as Map)['IsPaused'], isTrue);
      }
      expect(closed, 1);
    });

    test('sends only the newest place when pages turn faster than the server answers', () async {
      final slow = Completer<Object?>();
      final sut = newSut(answers: {...reports, 'POST /Sessions/Playing': slow})..moveTo(10);
      await pumpEventQueue();
      for (var ticks = 11; ticks < 30; ticks++) {
        sut.moveTo(ticks);
      }
      slow.complete(null);
      await pumpEventQueue();

      expect(sent(server), [('Playing', 10), ('Progress', 10), ('Progress', 29)]);
      await sut.close();
    });

    test('says nothing about a page that is already known, or a book that was not opened', () async {
      final sut = newSut();
      await sut.close();
      expect(server.requests, isEmpty);
      expect(closed, 0);

      sut.moveTo(10);
      await pumpEventQueue();
      final count = server.requests.length;
      sut.moveTo(10);
      await pumpEventQueue();
      expect(server.requests, hasLength(count));
    });

    test('saves quietly and seldom while something else plays', () async {
      final sut = newSut();
      isPlayerBusy = true;
      for (final (ticks, seconds) in [(10, 0), (20, 5), (30, 21), (40, 22)]) {
        now = DateTime(2026).add(Duration(seconds: seconds));
        sut.moveTo(ticks);
        await pumpEventQueue();
      }
      await sut.close();

      expect(sent(server), [('UserData', 10), ('UserData', 30), ('UserData', 40)]);
    });

    test('saves quietly when the server does not know the length, which would mark the book as read', () async {
      final sut = newSut(item: newBook(runtime: null))..moveTo(10);
      await pumpEventQueue();
      await sut.close();

      expect(sent(server), [('UserData', 10), ('UserData', 10)]);
    });

    test('does not stop what plays now', () async {
      final sut = newSut()..moveTo(10);
      await pumpEventQueue();
      isPlayerBusy = true;
      await sut.close();

      expect(sent(server).last, ('UserData', 10));
    });

    test('carries on after the server was away', () async {
      final sut = newSut(
        answers: {
          ...reports,
          'POST /Sessions/Playing': const Sequence([ServerUnreachable(''), 204]),
        },
      )..moveTo(10);
      await pumpEventQueue();
      expect(logger.errors, hasLength(1));

      sut.moveTo(20);
      await pumpEventQueue();
      await sut.close();

      expect(sent(server).last, ('Stopped', 20));
    });
  });

  group('BookPreferences', () {
    test('remember the direction of a series, not of every comic', () {
      final store = MemoryStore();
      BookPreferences sut() => BookPreferences(store, 'me');
      const first = BaseItemDto({'Id': 'c1', 'SeriesName': 'Cranes'});
      const second = BaseItemDto({'Id': 'c2', 'SeriesName': 'Cranes'});
      const other = BaseItemDto({'Id': 'c3', 'ParentId': 'folder'});

      sut().directionOf(first, initial: ReadingDirection.leftToRight).value = ReadingDirection.rightToLeft;

      expect(sut().directionOf(second, initial: ReadingDirection.leftToRight).value, ReadingDirection.rightToLeft);
      expect(sut().directionOf(other, initial: ReadingDirection.leftToRight).value, ReadingDirection.leftToRight);
    });

    test('belong to one person', () {
      final store = MemoryStore();
      BookPreferences(store, 'me').colours.value = PageColours.sepia;

      expect(BookPreferences(store, 'me').colours.value, PageColours.sepia);
      expect(BookPreferences(store, 'you').colours.value, PageColours.dark);
    });
  });

  group('Books', () {
    const library = BaseItemDto({'Id': 'lib', 'CollectionType': 'books'});

    (Books, FakeServer) newSut({
      Map<String, Object?> answers = const {},
      Map<String, List<int>> files = const {},
      Exception? failure,
    }) {
      final server = FakeServer(answers);
      final client = server.client();
      return (
        Books(
          client: client,
          library: Library(client: client, logger: MemoryLogger()),
          files: FakeFiles({for (final MapEntry(:key, :value) in files.entries) key: Uint8List.fromList(value)})
            ..failure = failure,
          logger: MemoryLogger(),
          isPlayerBusy: () => false,
        ),
        server,
      );
    }

    final comic = newZip({'1.png': newPicture(600, 900)});

    for (final (path, bytes, format) in [
      ('a.epub', const <int>[], BookFormat.text),
      ('a.pdf', const <int>[], BookFormat.pdf),
      ('a.mobi', const <int>[], BookFormat.other),
      ('a.cbz', comic, BookFormat.comic),
      // Comics are often named after the wrong way of packing.
      ('a.cbr', comic, BookFormat.comic),
      ('a.cbr', 'Rar!'.codeUnits, BookFormat.other),
      ('a.cbz', 'Rar!'.codeUnits, BookFormat.other),
      ('', const <int>[], BookFormat.other),
    ]) {
      test('identifies "$path" with ${bytes.length} bytes as ${format.name}', () async {
        final (sut, _) = newSut(files: {'b1': bytes});

        expect(await sut.identify(newBook(path: path)), format);
      });
    }

    test('opens books of text and comics', () async {
      final (sut, _) = newSut(files: {'b1': newZip(newNovel())});
      expect(await sut.open(newBook()), isA<OpenText>());

      final (other, _) = newSut(files: {'b1': comic});
      expect(await other.open(newBook(path: 'a.cbz')), isA<OpenComic>());
    });

    for (final (path, bytes, problem) in [
      ('a.epub', 'not a book'.codeUnits, BookProblem.damaged),
      ('a.epub', const <int>[], BookProblem.damaged),
      ('a.cbr', 'Rar!'.codeUnits, BookProblem.unsupported),
      ('a.pdf', '%PDF'.codeUnits, BookProblem.unsupported),
    ]) {
      test('says ${problem.name} about "$path" with ${bytes.length} bytes', () async {
        final (sut, _) = newSut(files: {'b1': bytes});

        await expectLater(
          sut.open(newBook(path: path)),
          throwsA(isA<BookException>().having((error) => error.problem, 'problem', problem)),
        );
      });
    }

    test('says when the server is away', () async {
      final (sut, _) = newSut(failure: const ServerUnreachable(''));

      await expectLater(sut.open(newBook()), throwsA(isA<ServerUnreachable>()));
    });

    test('finds the next book of the folder', () async {
      const books = [
        {'Id': 'b0'},
        {'Id': 'b1'},
        {'Id': 'b2'},
      ];
      final (sut, _) = newSut(
        answers: {
          'GET /Items': const {'Items': books, 'TotalRecordCount': 3},
        },
      );

      expect((await sut.getNext(newBook(extra: {'ParentId': 'f'})))?.id, 'b2');
      expect(await sut.getNext(const BaseItemDto({'Id': 'b2', 'ParentId': 'f'})), isNull);
      expect(await sut.getNext(newBook()), isNull);
    });

    test('gathers the files of one audiobook, and leaves a single one alone', () async {
      const files = [
        {'Id': 'a1', 'Album': 'Nine Winters'},
        {'Id': 'a2', 'Album': 'Nine Winters'},
        {'Id': 'x', 'Album': 'Another'},
      ];
      final (sut, _) = newSut(
        answers: {
          'GET /Items': const {'Items': files, 'TotalRecordCount': 3},
        },
      );
      Future<List<String?>> parts(Map<String, Object?> json) async => [
        for (final part in await sut.getParts(BaseItemDto(json))) part.id,
      ];

      expect(await parts({'Id': 'a2', 'Album': 'Nine Winters', 'ParentId': 'f'}), ['a1', 'a2']);
      expect(await parts({'Id': 'a2', 'ParentId': 'f'}), ['a2']);
      expect(await parts({'Id': 'a9', 'Album': 'Nine Winters', 'ParentId': 'f'}), ['a9']);
    });

    test('suggests what was started and what is new, without empty shelves', () async {
      final (sut, server) = newSut(
        answers: {
          'GET /UserItems/Resume': const Sequence([
            {
              'Items': [
                {'Id': 'b1'},
              ],
            },
            {'Items': <Object?>[]},
          ]),
          'GET /Items/Latest': const [
            {'Id': 'b2'},
          ],
        },
      );

      final shelves = await sut.getSuggestions(library);

      expect(shelves.map((shelf) => (shelf.kind, shelf.items.single.id)), [
        (BookShelfKind.continueReading, 'b1'),
        (BookShelfKind.latest, 'b2'),
      ]);
      expect(server.to('/UserItems/Resume').map((request) => request.uri.queryParameters['mediaTypes']), [
        'Book',
        'Audio',
      ]);
    });

    test('lists authors and genres of one library', () async {
      const page = {
        'Items': [
          {'Id': 'p1'},
        ],
        'TotalRecordCount': 1,
      };
      final (sut, server) = newSut(answers: {'GET /Persons': page, 'GET /Genres': page});

      final lists = [sut.getAuthors(library), sut.getGenres(library)];
      await Future.wait([for (final list in lists) list.ensure(0)]);

      expect(lists.map((list) => list[0]?.id), ['p1', 'p1']);
      expect(server.requests.map((request) => request.uri.queryParameters['parentId']), ['lib', 'lib']);
      expect(server.to('/Persons').single.uri.queryParameters['personTypes'], 'Author');
    });
  });
}
