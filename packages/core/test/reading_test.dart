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
  'POST /UserPlayedItems/b1': <String, Object?>{},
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
    late bool isFinished;
    late int noted;
    late int closed;

    ReadingReport newSut({BaseItemDto? item, Map<String, Object?> answers = reports, bool isUnnoted = false}) {
      server = FakeServer(answers);
      logger = MemoryLogger();
      now = DateTime(2026);
      isPlayerBusy = isFinished = false;
      noted = closed = 0;
      return ReadingReport(
        client: server.client(),
        logger: logger,
        item: item ?? newBook(),
        isPlayerBusy: () => isPlayerBusy,
        isFinished: () => isFinished,
        isUnnoted: isUnnoted,
        onNoted: () => noted++,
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
      expect((noted, closed), (1, 1));
    });

    test('says nothing of a book that is read without a note, not even at its end', () async {
      final sut = newSut(isUnnoted: true)..moveTo(10);
      await pumpEventQueue();
      sut.moveTo(20);
      isFinished = true;
      await sut.close();

      expect(server.requests, isEmpty);
      expect((noted, closed), (0, 1));
    });

    test('marks a book as read once it was finished', () async {
      final sut = newSut()..moveTo(10);
      isFinished = true;
      await sut.close();

      expect(sent(server).skip(2), [('Stopped', 10), ('b1', null)]);
      expect(server.requests.last.method, 'POST');
      expect((noted, closed), (1, 1));
    });

    test('ends once, and hears of no page after that', () async {
      final sut = newSut()..moveTo(10);
      await pumpEventQueue();
      final closing = sut.close();
      isFinished = true;
      sut.moveTo(20);
      await Future.wait([closing, sut.close()]);
      sut.moveTo(30);
      await pumpEventQueue();

      expect(sent(server), [('Playing', 10), ('Progress', 10), ('Stopped', 10)]);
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
      final unopened = newSut();
      await unopened.close();
      expect(server.requests, isEmpty);
      expect(noted, 0);

      final sut = newSut()..moveTo(10);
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
          isUnnoted: () => false,
          now: () => DateTime(2026),
          preferences: BookPreferences(MemoryStore(), 'me'),
        ),
        server,
      );
    }

    final comic = newZip({'1.png': newPicture(600, 900)});

    test('opens books of text and comics', () async {
      final (sut, _) = newSut(files: {'b1': newZip(newNovel())});
      expect(await sut.open(newBook()), isA<OpenText>());

      final (other, _) = newSut(files: {'b1': comic});
      expect(await other.open(newBook(path: 'a.cbz')), isA<OpenComic>());
      // Comics are often named after the wrong way of packing.
      expect(await other.open(newBook(path: 'a.cbr')), isA<OpenComic>());
    });

    for (final (path, bytes, problem) in [
      ('a.epub', 'not a book'.codeUnits, BookProblem.damaged),
      ('a.epub', const <int>[], BookProblem.damaged),
      ('a.cbr', 'Rar!'.codeUnits, BookProblem.unsupported),
      ('a.pdf', '%PDF'.codeUnits, BookProblem.unsupported),
      ('', const <int>[], BookProblem.unsupported),
    ]) {
      test('says ${problem.name} about "$path" with ${bytes.length} bytes', () async {
        final (sut, _) = newSut(files: {'b1': bytes});

        await expectLater(sut.open(newBook(path: path)), throwsProblem(problem));
      });
    }

    test('leaves every book once, and waits for one that is being closed', () async {
      final last = Completer<Object?>();
      final (sut, server) = newSut(answers: {...reports, 'POST /UserPlayedItems/b1': last});
      final before = sut.report(newBook(), isFinished: () => true)..moveTo(10);
      final open = sut.report(newBook(), isFinished: () => false)..moveTo(20);
      await pumpEventQueue();
      unawaited(before.close());
      var hasLeft = false;

      unawaited(sut.leave().then((_) => hasLeft = true));
      await pumpEventQueue();
      expect(sent(server).where((it) => it.$1 == 'Stopped'), [('Stopped', 10), ('Stopped', 20)]);
      expect(hasLeft, isFalse);
      last.complete(null);
      await pumpEventQueue();
      expect(hasLeft, isTrue);

      final count = server.requests.length;
      await open.close();
      await sut.leave();
      expect(server.requests, hasLength(count));
    });

    test('says when the server is away', () async {
      final (sut, _) = newSut(failure: const ServerUnreachable(''));

      await expectLater(sut.open(newBook()), throwsA(isA<ServerUnreachable>()));
    });

    test('finds the next of a series', () async {
      const comics = [
        {'Id': 'b0', 'Type': 'Book', 'SeriesName': 'Cranes'},
        {'Id': 'b1', 'Type': 'Book', 'SeriesName': 'Cranes'},
        {'Id': 'b2', 'Type': 'Book', 'SeriesName': 'Cranes'},
      ];
      final (sut, _) = newSut(
        answers: {
          'GET /Items': const {'Items': comics, 'TotalRecordCount': 3},
        },
      );
      BaseItemDto comic(String id) => BaseItemDto({'Id': id, 'Type': 'Book', 'SeriesName': 'Cranes', 'ParentId': 'f'});

      expect((await sut.getNext(comic('b1')))?.id, 'b2');
      expect(await sut.getNext(comic('b2')), isNull);
      expect(await sut.getNext(newBook(extra: {'ParentId': 'f'})), isNull);
    });
  });
}
