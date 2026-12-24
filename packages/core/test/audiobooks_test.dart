import 'package:core/core.dart';
import 'package:test/test.dart';

import 'fakes.dart';

const _hour = Duration(hours: 1);

/// A file of an hour. [heard] is in minutes, and [day] when that was.
Map<String, Object?> newBookFile(
  String id, {
  String? name,
  String? book,
  String folder = 'f',
  int heard = 0,
  bool isPlayed = false,
  int? day,
}) => {
  'Id': id,
  'Name': name ?? id,
  'Type': 'AudioBook',
  'MediaType': 'Audio',
  'Album': book,
  'ParentId': folder,
  'Artists': ['Writer'],
  'AlbumArtist': 'Writer',
  'AlbumArtists': [
    {'Id': 'w1', 'Name': 'Writer'},
  ],
  'RunTimeTicks': _hour.inTicks,
  'UserData': {
    'Played': isPlayed,
    'PlaybackPositionTicks': Duration(minutes: heard).inTicks,
    if (day != null) 'LastPlayedDate': DateTime.utc(2026, 1, day).toIso8601String(),
  },
};

Future<List<Audiobook>> _read(List<Map<String, Object?>> files) => Audiobooks(
  client: FakeServer({
    'GET /Items': {'Items': files},
  }).client(),
).getAll();

void main() {
  test('files of a book are one book, and the books are in order', () async {
    final books = await _read([
      newBookFile('b1', name: 'Part 1', book: 'The Way'),
      newBookFile('b2', name: 'Part 2', book: 'The Way'),
      newBookFile('b3', name: 'Áway', book: 'Áway'),
      newBookFile('b4', name: 'Zoo'),
    ]);

    expect([for (final book in books) (book.name, book.files.length)], [('Áway', 1), ('The Way', 2), ('Zoo', 1)]);
    expect(books.first.author, 'Writer');
  });

  test('books of the same name in two places are two', () async {
    final books = await _read([
      for (final folder in ['f1', 'f2'])
        for (final number in [1, 2]) newBookFile('$folder$number', book: 'Tales', folder: folder),
    ]);

    expect([for (final book in books) book.files.length], [2, 2]);
  });

  group('someone', () {
    Future<Audiobook> read(List<Map<String, Object?>> files) async => (await _read(files)).single;

    test('who never began starts with the first file', () async {
      final book = await read([newBookFile('b1', book: 'B'), newBookFile('b2', book: 'B')]);

      expect((book.isBegun, book.progress, book.current, book.playedAt), (false, 0, 0, null));
    });

    test('goes on in the file they are in', () async {
      final book = await read([
        newBookFile('b1', book: 'B', isPlayed: true, day: 1),
        newBookFile('b2', book: 'B', heard: 30, day: 2),
      ]);

      expect((book.isBegun, book.progress, book.current), (true, 0.75, 1));
      expect(book.playedAt, DateTime.utc(2026, 1, 2));
    });

    test('goes on with the file after the one that is over', () async {
      final book = await read([newBookFile('b1', book: 'B', isPlayed: true, day: 1), newBookFile('b2', book: 'B')]);

      expect((book.isBegun, book.progress, book.current), (true, 0.5, 1));
    });

    test('goes on where they were last, also with an earlier file left in the middle', () async {
      final book = await read([
        newBookFile('b1', book: 'B', heard: 50, day: 1),
        newBookFile('b2', book: 'B', heard: 3, day: 2),
      ]);

      expect(book.current, 1);
    });

    test('who is through starts again, and is not in the middle of it', () async {
      final book = await read([
        newBookFile('b1', book: 'B', isPlayed: true, day: 1),
        newBookFile('b2', book: 'B', isPlayed: true, day: 2),
      ]);

      expect((book.isBegun, book.progress, book.current), (false, 1, 0));
    });

    test('who hears it a second time is where they are', () async {
      final book = await read([newBookFile('b1', heard: 15, isPlayed: true, day: 3)]);

      expect((book.isBegun, book.progress, book.current), (true, 0.25, 0));
    });
  });
}
