import 'package:core/core.dart';
import 'package:test/test.dart';

import 'audiobooks_test.dart' show newBookFile;
import 'fake_music.dart';
import 'fakes.dart';

MediaSearch _over(List<Map<String, Object?>> items) => _of(FakeMusic(items));

MediaSearch _of(FakeMusic server) {
  final client = server.client();
  final library = Library(client: client, logger: MemoryLogger());
  return MediaSearch(
    client: client,
    shelves: MediaShelves(
      client: client,
      library: library,
      videos: newVideos(client: client, library: library),
      logger: MemoryLogger(),
      now: () => DateTime.utc(2026),
    ),
  );
}

Future<String?> _best(List<Map<String, Object?>> items, MediaWish wish) async =>
    (await _over(items).findBest(wish))?.id;

void main() {
  test('only a wish without a word is empty', () {
    expect(const MediaWish().isEmpty, isTrue);
    expect(const MediaWish(words: ' ', song: '').isEmpty, isTrue);
    expect(const MediaWish(artist: 'x').isEmpty, isFalse);
  });

  test('all that goes by a name comes by kind', () async {
    final found = await _over([
      aPlaylist('Night songs'),
      anArtist('Nightwish'),
      anAlbum('Night'),
      aSong('One Night'),
      newBookFile('b1', name: 'Part 1', book: 'The Night Ferry'),
      newBookFile('b2', name: 'Part 2', book: 'The Night Ferry'),
      aSong('Day'),
      aFilm('Night Boat'),
      aSeries('Nights'),
    ]).find('night');

    expect(
      [
        for (final items in found) [for (final item in items) item.id],
      ],
      [
        ['song One Night'],
        ['album Night'],
        ['artist Nightwish'],
        ['list Night songs'],
        ['b1'],
        ['film Night Boat'],
        ['series Nights'],
        <String>[],
      ],
    );
  });

  group('what someone says', () {
    test('means a song before an album, an artist, a playlist, a book, a film and a series of the same name', () async {
      final all = [
        aSeries('Home'),
        aFilm('Home'),
        newBookFile('b1', name: 'Home'),
        aPlaylist('Home'),
        anArtist('Home'),
        anAlbum('Home'),
        aSong('Home'),
      ];
      final order = [
        for (var count = all.length; count > 0; count--)
          await _best(all.sublist(0, count), const MediaWish(words: 'home')),
      ];

      expect(order, ['song Home', 'album Home', 'artist Home', 'list Home', 'b1', 'film Home', 'series Home']);
    });

    test('means what has exactly that name before what only holds it', () async {
      final best = await _best([
        aSong('Going Home Again'),
        aSong('Home Again'),
        anArtist('Home'),
      ], const MediaWish(words: 'Home'));

      expect(best, 'artist Home');
    });

    test('means what begins with it before what has it somewhere', () async {
      final best = await _best([aSong('Going Home'), anAlbum('Home Again')], const MediaWish(words: 'home'));

      expect(best, 'album Home Again');
    });

    test('means the favourite, and then the one played most, of songs with one name', () async {
      final songs = [
        aSong('Home', id: 'never'),
        aSong('Home', id: 'often', plays: 9),
        aSong('Home', id: 'favourite', isFavorite: true),
      ];

      expect(await _best(songs, const MediaWish(words: 'home')), 'favourite');
      expect(await _best(songs.sublist(0, 2), const MediaWish(words: 'home')), 'often');
    });

    test('may leave out accents, signs and the first word', () async {
      for (final (name, said) in [
        ('Café', 'CAFE'),
        ("Don't Stop", "don't stop"),
        ("Don't Stop", 'dont stop'),
        ("It's", 'its'),
        ('The Wall', 'wall'),
        ('Wall', 'the wall'),
        ('Hip-Hop', 'hip hop'),
        ('Simon & Garfunkel', 'simon and garfunkel'),
        ('U & I', 'u and i'),
      ]) {
        expect(await _best([aSong('x $name'), aSong(name)], MediaWish(words: said)), 'song $name', reason: said);
        expect(await _best([aSong('x $name')], MediaWish(words: said)), 'song x $name', reason: said);
      }
    });

    test('may leave out signs in the name of an artist', () async {
      final items = [anArtist('Simon & Garfunkel'), aSong('Home', by: 'Simon & Garfunkel'), aSong('Home', id: 'other')];

      expect(await _best(items, const MediaWish(words: 'home by simon and garfunkel')), 'song Home');
      expect(await _best(items, const MediaWish(words: 'simon and garfunkel')), 'artist Simon & Garfunkel');
    });

    test('is looked for once when something is called that, or there is no other word', () async {
      final server = FakeMusic([aSong('Going Home'), aSong('Night Boat'), aSong('Sand')]);
      for (final words in ['night boat', 'home', 'and']) {
        await _of(server).findBest(MediaWish(words: words, song: words));
        expect(server.requests.where((request) => request.uri.path == '/Items'), hasLength(1));
        server.requests.clear();
      }
    });

    test('may name whose it is', () async {
      final items = [
        anArtist('One'),
        anArtist('Two'),
        aSong('Home', id: 'first', by: 'One', isFavorite: true),
        aSong('Home', id: 'second', by: 'Two'),
      ];

      expect(await _best(items, const MediaWish(words: 'Home by two')), 'second');
      expect(await _best(items, const MediaWish(words: 'home by two', song: 'Home', artist: 'Two')), 'second');
    });

    test('means the artist of exactly that name, however many others have it in theirs', () async {
      final items = [
        for (var number = 0; number < mediaArtistLimit; number++) anArtist('$number Two'),
        anArtist('Two'),
        aSong('Home', by: 'Two'),
      ];

      expect(await _best(items, const MediaWish(words: 'home by two')), 'song Home');
    });

    test('may have "by" in the name', () async {
      final items = [
        anArtist('Ben E. King'),
        anArtist('Me'),
        aSong('Stand', by: 'Me'),
        aSong('Stand by Me', id: 'king', by: 'Ben E. King'),
      ];

      expect(await _best(items, const MediaWish(words: 'stand by me')), 'king');
      expect(await _best(items, const MediaWish(words: 'stand by me by ben e. king')), 'king');
    });

    test('may be a book by its writer, or all of an artist', () async {
      final items = [
        anArtist('Writer'),
        for (final writer in ['Nobody', 'Writer'])
          for (final part in [1, 2])
            newBookFile('$writer$part', name: 'Part $part', book: 'Tales', folder: writer)
              ..['AlbumArtists'] = [
                {'Id': 'artist $writer', 'Name': writer},
              ],
      ];

      expect(await _best(items, const MediaWish(words: 'tales by writer')), 'Writer1');
      expect(await _best(items, const MediaWish(words: 'writer', artist: 'Writer')), 'artist Writer');
    });

    test('means the album or the playlist when that was heard', () async {
      final items = [aSong('Home'), anAlbum('Home'), aPlaylist('Home')];

      expect(await _best(items, const MediaWish(words: 'home', album: 'Home')), 'album Home');
      expect(await _best(items, const MediaWish(words: 'home', playlist: 'Home')), 'list Home');
    });

    test('means a genre only when that was heard, and only by its whole name', () async {
      final items = [aSong('Folk Tale'), aGenre('Hip-Hop'), aGenre('Folk')];

      expect(await _best(items, const MediaWish(words: 'folk', genre: 'Folk')), 'genre Folk');
      expect(await _best(items, const MediaWish(words: 'hip hop', genre: 'hip hop')), 'genre Hip-Hop');
      expect(await _best(items, const MediaWish(words: 'folk')), 'song Folk Tale');
      expect(await _best(items, const MediaWish(words: 'hop', genre: 'Hop')), isNull);
    });

    test('counts as a whole when its parts lead nowhere', () async {
      final best = await _best([aSong('Home')], const MediaWish(words: 'home', song: 'Hum', artist: 'Nobody'));

      expect(best, 'song Home');
    });

    test('is never guessed', () async {
      final items = [anArtist('Two'), aSong('Home', by: 'One')];

      expect(await _best(items, const MediaWish(words: 'away')), isNull);
      expect(await _best(items, const MediaWish(words: 'home by two')), isNull);
      expect(await _best(items, const MediaWish(words: 'home by nobody')), isNull);
      expect(await _best([aSong('Hear Things')], const MediaWish(words: 'heart')), isNull);
    });
  });
}
