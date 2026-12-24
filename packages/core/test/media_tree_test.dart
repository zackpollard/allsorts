import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'audiobooks_test.dart' show newBookFile;
import 'fake_music.dart';
import 'fakes.dart';

/// Places below the four at the top.
const _levels = 3;

/// The longest list that a car takes, in bytes. Text is sent with two for each character.
const _listBytes = 200000;

class _Context {
  _Context([Iterable<Map<String, Object?>> items = const [], this.onDevice]) : server = FakeMusic(items);

  final FakeMusic server;
  final MediaOnDevice? onDevice;
  final store = MemoryStore();
  final logger = MemoryLogger();
  var now = DateTime.utc(2026, 2);
  late final client = server.client();
  late final library = Library(client: client, logger: logger);
  late final memory = MediaMemory(store: store, accountId: 'a', isKnown: () => true, now: () => now);
  late final tree = newTree();
  late final changes = <String>[];

  /// As after a restart.
  MediaTree newTree() => MediaTree(
    client: client,
    library: library,
    music: Music(client: client, library: library, logger: logger, store: store, accountId: 'a'),
    memory: memory,
    say: (word) => word.name,
    logger: logger,
    now: () => now,
    onDevice: onDevice,
  );

  void left(List<String> ids, {int index = 0, String type = 'Audio', Duration position = Duration.zero}) =>
      memory.last.value = LastQueue(
        title: MediaTitle.of(BaseItemDto({'Id': ids[index], 'Name': 'Left ${ids[index]}', 'Type': type})),
        left: Halfway(itemIds: ids, index: index, position: position),
      );

  Future<List<(String, String)>> list(String id) async => [
    for (final entry in await tree.open(id)) (entry.id, entry.title),
  ];

  Future<List<String?>> play(String id) async => _describe(await tree.play(id));
}

/// The IDs of what plays, from where it starts.
List<String?> _describe(MediaPlay play) => [for (final item in play.items.skip(play.start)) item.id];

Matcher _fails(MediaProblem problem) =>
    throwsA(isA<MediaException>().having((error) => error.problem, 'problem', problem));

int _measure(MediaEntry entry, JellyfinClient client) => [
  entry.id,
  entry.title,
  entry.detail,
  entry.heading ?? '',
  entry.picture?.uri(client, width: 512).toString() ?? '',
].fold(0, (sum, text) => sum + 2 * text.length);

/// Some of everything.
List<Map<String, Object?>> _collect({required int count}) => [
  for (var number = 0; number < count; number++) ...[
    anAlbum('${_letters[number % _letters.length]} album $number', by: 'Artist $number', genre: 'Genre $number'),
    anArtist('Artist $number'),
    aGenre('Genre $number'),
    aSong(
      'Song $number',
      by: 'Artist $number',
      album: '${_letters[number % _letters.length]} album $number',
      genre: 'Genre $number',
      isFavorite: true,
      plays: 1,
      at: DateTime.utc(2026),
    ),
  ],
];

const _letters = ['A', 'B', 'S', 'S', 'S', 'É', '2', 'Щ', '音'];

void main() {
  test('there are four places at the top, whatever the server says', () {
    final tabs = _Context().tree.tabs;

    expect(
      [for (final tab in tabs) (tab.id, tab.title, tab.opens)],
      const [
        ('home', 'home', true),
        ('library', 'library', true),
        ('playlists', 'playlists', true),
        ('books', 'books', true),
      ],
    );
  });

  group('home', () {
    final songs = [
      for (var number = 1; number <= 3; number++)
        aSong('Song $number', by: 'Her', album: 'First', plays: 1, at: DateTime.utc(2026, 1, 10 + number)),
      aSong('Other 1', by: 'Him', album: 'Second', plays: 1, at: DateTime.utc(2026, 1, 20)),
      aSong('Other 2', by: 'Him', album: 'Second', plays: 1, at: DateTime.utc(2026, 1, 19)),
      aSong('Alone', by: 'Him', album: 'Third', plays: 1, at: DateTime.utc(2026, 1, 25), isFavorite: true),
      aSong('Never'),
    ];

    test('has everything to go on with, and all of it plays', () async {
      final ctx = _Context([...songs, newBookFile('b1', name: 'Tales', heard: 15, day: 3), newBookFile('b2')]);
      ctx.server.addPlaylist(aPlaylist('Trip'), [songs.first]);
      await ctx.memory.notePlaylist(BaseItemDto(aPlaylist('Trip')));
      ctx.left(['song Song 1'], position: const Duration(seconds: 9));

      final entries = await ctx.tree.open('home');

      expect(
        [for (final entry in entries) (entry.heading, entry.title, entry.id)],
        const [
          ('shuffle', 'everything', 'play/everything'),
          ('shuffle', 'favorites', 'play/favorites'),
          ('shuffle', 'mix', 'play/mix/song Song 1'),
          ('recent', 'goOn', 'play/goOn'),
          ('recent', 'Tales', 'play/book/b1'),
          ('recent', 'Trip', 'play/playlist/list Trip'),
          ('recent', 'Second', 'play/album/album Second'),
          ('recent', 'First', 'play/album/album First'),
        ],
      );
      expect(entries.map((entry) => entry.opens), everyElement(isFalse));
      expect((entries[3].detail, entries[4].progress), ('Left song Song 1', 0.25));
    });

    test('names the albums of single songs when there is nothing else', () async {
      final ctx = _Context([aSong('Alone', by: 'Him', album: 'Third', plays: 1, at: DateTime.utc(2026))]);

      final entries = await ctx.tree.open('home');

      expect((entries.last.title, entries.last.detail), ('Third', 'Him'));
      expect(entries.last.picture, const Artwork(itemId: 'album Third', type: ImageType.primary, tag: 'tag'));
    });

    test('says the book that is on only once', () async {
      final ctx = _Context([
        newBookFile('b1', name: 'Part 1', book: 'Tales', isPlayed: true, day: 1),
        newBookFile('b2', name: 'Part 2', book: 'Tales', heard: 5, day: 2),
      ]);
      ctx.memory.last.value = LastQueue(
        title: MediaTitle.of(BaseItemDto(newBookFile('b2', name: 'Part 2', book: 'Tales'))),
        left: const Halfway(itemIds: ['b1', 'b2'], index: 1, position: Duration.zero),
      );

      final entry = (await ctx.tree.open('home')).single;

      expect((entry.id, entry.detail), ('play/goOn', 'Tales · Writer'));
    });

    test('is there without the server, and corrected when it has answered', () async {
      final ctx = _Context(songs);
      final before = await ctx.tree.open('home');
      ctx.tree.changes.listen(ctx.changes.add);
      final held = Completer<Object?>();
      final answer = ctx.server.answers['GET /Items'];
      ctx.server.answers['GET /Items'] = held;

      expect(await ctx.tree.open('home'), before);
      expect(ctx.changes, isEmpty);

      ctx.server.answers['GET /Items'] = answer;
      held.complete({
        'Items': [songs.last],
      });
      await pumpEventQueue();

      expect(ctx.changes, ['home']);
      expect(await ctx.list('home'), hasLength(3));
    });

    test('does not ask again at once, or tell of a change when there is none', () async {
      final ctx = _Context(songs);
      await ctx.tree.open('home');
      ctx.tree.changes.listen(ctx.changes.add);
      await ctx.tree.open('home');
      await pumpEventQueue();
      final asked = ctx.server.requests.length;

      await ctx.tree.open('home');
      await pumpEventQueue();
      expect(ctx.server.requests, hasLength(asked));

      ctx.now = ctx.now.add(mediaRecentsRest);
      await ctx.tree.open('home');
      await pumpEventQueue();
      expect(ctx.server.requests.length, greaterThan(asked));
      expect(ctx.changes, isEmpty);
    });

    test('stays as it is while the server is away', () async {
      final ctx = _Context(songs);
      final before = await ctx.tree.open('home');
      ctx.server.answers['GET /Items'] = const ServerUnreachable('away');
      ctx.now = ctx.now.add(mediaRecentsRest);

      expect(await ctx.tree.open('home'), before);
      await pumpEventQueue();
      expect(await ctx.tree.open('home'), before);
      expect(ctx.logger.errors, isEmpty);
    });

    test('is something else when another title is on', () async {
      final ctx = _Context(songs);
      ctx.tree.changes.listen(ctx.changes.add);

      ctx.left(['s1', 's2']);
      ctx.left(['s1', 's2'], position: const Duration(seconds: 30));
      ctx.left(['s1', 's2'], index: 1);

      expect(ctx.changes, ['home', 'home']);
    });

    group('asks for all books', () {
      late _Context ctx;
      setUp(() async {
        ctx = _Context([...songs, newBookFile('b1', heard: 5), newBookFile('b2')])..left(['s1', 's2']);
        await ctx.tree.open('home');
      });

      Iterable<ApiRequest> asked() =>
          ctx.server.to('/Items').where((request) => request.uri.queryParameters['includeItemTypes'] == 'AudioBook');

      Future<void> openLater() async {
        ctx.now = ctx.now.add(mediaRecentsRest);
        await ctx.tree.open('home');
        await pumpEventQueue();
      }

      test('no more often because one song follows another', () async {
        ctx.left(['s1', 's2'], index: 1);
        ctx.library.markChanged(LibraryChange.marked({'s1'}));
        await openLater();
        expect(asked(), hasLength(1));
      });

      test('again once someone has listened to one, or marked it', () async {
        ctx.left(['b1'], type: 'AudioBook');
        await openLater();
        expect(asked(), hasLength(2));

        ctx.left(['s1']);
        await openLater();
        expect(asked(), hasLength(3));

        ctx.library.markChanged(LibraryChange.marked({'b2'}));
        await openLater();
        expect(asked(), hasLength(4));
      });
    });

    test('leaves out playlists that are gone', () async {
      final ctx = _Context(songs);
      await ctx.memory.notePlaylist(BaseItemDto(aPlaylist('Gone')));

      expect([for (final entry in await ctx.tree.open('home')) entry.title], isNot(contains('Gone')));
    });
  });

  group('a long list', () {
    for (final (count, isWhole) in [(1, true), (199, true), (200, true), (201, false), (5000, false)]) {
      test('of $count is ${isWhole ? 'one list' : 'cut by letter'}', () async {
        final ctx = _Context(_collect(count: count));

        final entries = await ctx.tree.open('albums');
        final parts = isWhole ? [entries] : [for (final entry in entries) await ctx.tree.open(entry.id)];

        expect(entries.map((entry) => entry.opens), everyElement(!isWhole));
        expect([
          entries.length,
          for (final part in parts) part.length,
        ], everyElement(inInclusiveRange(1, mediaListLimit)));
        expect({for (final part in parts) ...part.map((entry) => entry.id)}, hasLength(count));
      });
    }

    test('of nothing says so', () async {
      final ctx = _Context();

      for (final id in ['home', 'albums', 'artists', 'genres', 'favorites', 'playlists', 'books', 'albums/s/1']) {
        await expectLater(ctx.tree.open(id), _fails(MediaProblem.nothingHere), reason: id);
      }
    });

    test('is asked for once, and again when it is old or something new has come', () async {
      final ctx = _Context(_collect(count: 201));
      final first = (await ctx.tree.open('albums')).first;
      Iterable<ApiRequest> asked() => ctx.server.to('/Items');
      await ctx.tree.open(first.id);
      expect(asked(), hasLength(1));

      ctx.library.markChanged(LibraryChange.marked({'x'}));
      await ctx.tree.open(first.id);
      expect(asked(), hasLength(1));

      ctx.library.markChanged(LibraryChange.content({'music'}));
      await ctx.tree.open(first.id);
      expect(asked(), hasLength(2));

      ctx.now = ctx.now.add(mediaListLife);
      await ctx.tree.open(first.id);
      expect(asked(), hasLength(3));
    });

    test('of favourites is asked for again when someone marks something', () async {
      final ctx = _Context([aSong('One', isFavorite: true)]);
      expect(await ctx.list('favorites'), hasLength(2));

      ctx.server.items.add(aSong('Two', isFavorite: true));
      ctx.library.markChanged(LibraryChange.marked({'song Two'}));

      expect(await ctx.list('favorites'), hasLength(3));
    });
  });

  group('all of it', () {
    /// Opens what opens, each time as after a restart, and returns how many entries there are.
    Future<int> walk(_Context ctx, String id, {required int level, required bool playsAll}) async {
      final entries = await ctx.newTree().open(id);
      expect(entries.length, inInclusiveRange(1, mediaListLimit), reason: id);
      expect({for (final entry in entries) entry.id}, hasLength(entries.length), reason: id);
      expect(entries.fold(0, (sum, entry) => sum + _measure(entry, ctx.client)), lessThan(_listBytes), reason: id);
      var count = entries.length;
      for (final (index, entry) in entries.indexed) {
        if (entry.opens) {
          expect(level, lessThan(_levels), reason: '${entry.id} is too deep');
          count += await walk(ctx, entry.id, level: level + 1, playsAll: playsAll);
        } else if (playsAll || index % 100 == 0) {
          final MediaPlay(:items, :start) = await ctx.newTree().play(entry.id);
          expect(items.length, inInclusiveRange(1, queueLimit), reason: entry.id);
          expect(start, inInclusiveRange(0, items.length - 1), reason: entry.id);
        }
      }
      return count;
    }

    /// [suffix] goes behind every name.
    _Context collect(int count, {String suffix = ''}) {
      final all = _collect(count: count);
      final songs = [...all.where((item) => item['Type'] == 'Audio')];
      final playlists = [for (var number = 0; number < count; number++) aPlaylist('List $number')];
      final books = [for (var number = 0; number < count; number++) newBookFile('b$number', heard: number % 60)];
      for (final item in [...all, ...playlists, ...books]) {
        for (final field in ['Name', 'SortName', 'Album', 'AlbumArtist']) {
          item.update(field, (name) => '$name$suffix', ifAbsent: () => null);
        }
        if (!books.contains(item)) {
          item['UserData'] = {'IsFavorite': true, 'Played': true, 'LastPlayedDate': '2026-01-01T00:00:00Z'};
        }
      }
      final ctx = _Context([...all, ...books]);
      for (final (index, playlist) in playlists.indexed) {
        ctx.server.addPlaylist(playlist, [...songs.take(index == 0 ? 400 : 1)]);
      }
      return ctx..left(['song Song 0']);
    }

    for (final (count, playsAll) in [(1, true), (60, true), (201, false), (1000, false)]) {
      test('can be opened or played with $count of each kind, and is never too deep or too much', () async {
        final ctx = collect(count);

        for (final tab in ctx.tree.tabs) {
          await walk(ctx, tab.id, level: 1, playsAll: playsAll);
        }
      }, timeout: const Timeout.factor(4));
    }

    test('is not too much with very long names in letters of two halves', () async {
      final ctx = collect(201, suffix: ' ${'🎻' * 300}');

      for (final tab in ctx.tree.tabs) {
        await walk(ctx, tab.id, level: 1, playsAll: false);
      }
    });
  });

  group('the library', () {
    test('has albums that play, and artists and genres that open', () async {
      final ctx = _Context(_collect(count: 1));

      expect(await ctx.list('library'), hasLength(4));
      final [album] = await ctx.tree.open('albums');
      final [artist] = await ctx.tree.open('artists');
      final [genre] = await ctx.tree.open('genres');

      expect(
        (album.id, album.opens, album.isTile, album.detail),
        ('play/album/album A album 0', false, true, 'Artist 0'),
      );
      expect((artist.id, artist.opens, artist.isTile), ('artist/artist Artist 0', true, true));
      expect((genre.id, genre.opens, genre.isTile), ('genre/genre Genre 0', true, false));
    });

    test('leaves out those who only wrote books', () async {
      final ctx = _Context([anArtist('Singer')]);
      await ctx.tree.open('artists');

      // There are none of them in a library of music.
      expect(ctx.server.to('/Artists/AlbumArtists').single.uri.queryParameters['parentId'], 'music');
    });

    test('opens an artist with Shuffle on top of the albums', () async {
      final ctx = _Context([
        anArtist('Her'),
        anAlbum('First', by: 'Her'),
        anAlbum('Other', by: 'Him'),
        aSong('One', by: 'Her', album: 'First'),
        aSong('Two', by: 'Her', album: 'First'),
      ]);

      expect(await ctx.list('artist/artist Her'), [
        ('shuffle/artist/artist Her', 'shuffle'),
        ('play/album/album First', 'First'),
      ]);
      final all = await ctx.tree.play('shuffle/artist/artist Her');
      expect((all.isShuffled, all.items.length), (true, 2));
      expect(await ctx.play('play/album/album First'), ['song One', 'song Two']);
    });

    test('has the songs of an artist without albums', () async {
      final ctx = _Context([anArtist('Guest'), aSong('One', by: 'Guest'), aSong('Two', by: 'Guest')]);

      expect(await ctx.list('artist/artist Guest'), [
        ('shuffle/artist/artist Guest', 'shuffle'),
        ('play/artist/artist Guest/0/song One', 'One'),
        ('play/artist/artist Guest/1/song Two', 'Two'),
      ]);
      expect(await ctx.play('play/artist/artist Guest/1/song Two'), ['song Two']);
      expect((await ctx.tree.play('play/artist/artist Guest/1/song Two')).items, hasLength(2));
    });

    test('says that there is nothing of an artist', () {
      final ctx = _Context([anArtist('Nobody')]);

      expect(ctx.tree.open('artist/artist Nobody'), _fails(MediaProblem.nothingHere));
    });

    test('has the genres of every library of music', () async {
      final ctx = _Context([aGenre('Rock'), aGenre('Jazz')]);
      ctx.server.answers['GET /UserViews'] = {
        'Items': [
          {'Id': 'music', 'CollectionType': 'music'},
          {'Id': 'films', 'CollectionType': 'movies'},
          {'Id': 'music', 'CollectionType': 'music'},
        ],
      };

      expect(await ctx.list('genres'), [('genre/genre Jazz', 'Jazz'), ('genre/genre Rock', 'Rock')]);
      expect(ctx.server.to('/Genres'), hasLength(2));
    });

    test('has favourites of four kinds, and Shuffle for the songs', () async {
      final ctx = _Context([
        anAlbum('Album', isFavorite: true),
        anAlbum('Other'),
        anArtist('Artist', isFavorite: true),
        aSong('One', isFavorite: true),
        aSong('Two', isFavorite: true),
        aSong('Three'),
      ]);
      ctx.server.addPlaylist(aPlaylist('List', isFavorite: true), []);

      final entries = await ctx.tree.open('favorites');

      expect(
        [for (final entry in entries) (entry.heading, entry.id, entry.opens)],
        const [
          (null, 'play/favorites', false),
          ('albums', 'play/album/album Album', false),
          ('artists', 'artist/artist Artist', true),
          ('playlists', 'playlist/list List', true),
          ('songs', 'play/favoriteSongs/song One', false),
          ('songs', 'play/favoriteSongs/song Two', false),
        ],
      );
      expect((await ctx.tree.play('play/favorites')).items, hasLength(2));
      final MediaPlay(:items, :start, :isShuffled) = await ctx.tree.play('play/favoriteSongs/song Two');
      expect((items.length, start, isShuffled), (2, 1, false));
    });

    test('takes the favourites around the chosen one of a very long list', () async {
      final ctx = _Context([for (var number = 0; number < 1000; number++) aSong('Song $number', isFavorite: true)]);

      final MediaPlay(:items, :start) = await ctx.tree.play('play/favoriteSongs/song Song 700');

      expect((items.length, items[start].id), (queueLimit, 'song Song 700'));
    });

    test('says when a favourite is one no longer', () {
      final ctx = _Context([aSong('One', isFavorite: true)]);

      expect(ctx.tree.play('play/favoriteSongs/song Two'), _fails(MediaProblem.nothingHere));
    });
  });

  group('playlists', () {
    _Context collect({int songs = 3}) {
      final all = [for (var number = 0; number < songs; number++) aSong('Song $number')];
      final ctx = _Context(all);
      for (final name in ['Alpha', 'Beta', 'Gamma']) {
        ctx.server.addPlaylist(aPlaylist(name), all);
      }
      return ctx;
    }

    test('come with the last used first', () async {
      final ctx = collect();
      expect({for (final entry in await ctx.tree.open('playlists')) entry.heading}, {null});

      await ctx.tree.play('play/playlist/list Gamma');
      await pumpEventQueue();

      expect(
        [for (final entry in await ctx.tree.open('playlists')) (entry.heading, entry.title)],
        const [('lastPlayed', 'Gamma'), ('allPlaylists', 'Alpha'), ('allPlaylists', 'Beta')],
      );
    });

    test('have Shuffle and In order above their songs, which take the list along', () async {
      final ctx = collect();

      expect(await ctx.list('playlist/list Alpha'), const [
        ('shuffle/playlist/list Alpha', 'shuffle'),
        ('play/playlist/list Alpha', 'inOrder'),
        ('play/playlist/list Alpha/0/song Song 0', 'Song 0'),
        ('play/playlist/list Alpha/1/song Song 1', 'Song 1'),
        ('play/playlist/list Alpha/2/song Song 2', 'Song 2'),
      ]);
      final MediaPlay(:items, :start, :isShuffled) = await ctx.tree.play('play/playlist/list Alpha/1/song Song 1');
      expect((items.length, start, isShuffled), (3, 1, false));
      expect((await ctx.tree.play('shuffle/playlist/list Alpha')).isShuffled, isTrue);
    });

    test('that are longer than the queue play the first part of it', () async {
      final ctx = collect(songs: queueLimit + 1);

      expect(await ctx.tree.open('playlist/list Alpha'), hasLength(mediaListLimit));
      expect((await ctx.tree.play('play/playlist/list Alpha')).items, hasLength(queueLimit));
    });

    test('may have the same song twice', () async {
      final ctx = _Context();
      ctx.server.addPlaylist(aPlaylist('Twice'), [aSong('One'), aSong('Two'), aSong('One')]);

      expect((await ctx.tree.play('play/playlist/list Twice/2/song One')).start, 2);
    });

    test('play the song that was meant when someone has changed them', () async {
      final ctx = collect();
      ctx.server.entries['list Alpha'] = [aSong('Song 2'), aSong('Song 0')];

      expect(await ctx.play('play/playlist/list Alpha/2/song Song 2'), ['song Song 2', 'song Song 0']);
      await expectLater(ctx.tree.play('play/playlist/list Alpha/1/song Song 1'), _fails(MediaProblem.nothingHere));
    });

    test('leave out videos', () async {
      final ctx = _Context();
      ctx.server.addPlaylist(aPlaylist('Mixed'), [
        {'Id': 'v', 'Name': 'Video', 'Type': 'MusicVideo', 'MediaType': 'Video'},
        aSong('One'),
      ]);

      expect(await ctx.list('playlist/list Mixed'), hasLength(3));
      expect(await ctx.play('play/playlist/list Mixed'), ['song One']);
    });
  });

  group('books', () {
    test('come with the begun ones first, and how far', () async {
      final ctx = _Context([
        newBookFile('b1', name: 'Alpha'),
        newBookFile('b2', name: 'Beta', heard: 15, day: 1),
        newBookFile('b3', name: 'Gamma', heard: 30, day: 2),
        newBookFile('b4', name: 'Omega', isPlayed: true, day: 3),
      ]);

      expect(
        [for (final entry in await ctx.tree.open('books')) (entry.heading, entry.title, entry.progress, entry.opens)],
        const [
          ('begun', 'Gamma', 0.5, true),
          ('begun', 'Beta', 0.25, true),
          ('allBooks', 'Alpha', 0, true),
          ('allBooks', 'Omega', 1, true),
        ],
      );
    });

    test('have Go on, and then their files', () async {
      final ctx = _Context([
        newBookFile('b1', name: 'Part 1', book: 'Tales', isPlayed: true, day: 1),
        newBookFile('b2', name: 'Part 2', book: 'Tales', heard: 30, day: 2),
        newBookFile('b3', name: 'Part 3', book: 'Tales'),
      ]);

      final entries = await ctx.tree.open('book/b1');

      expect(
        [for (final entry in entries) (entry.id, entry.title, entry.detail)],
        const [
          ('play/book/b1', 'goOn', 'Part 2'),
          ('play/book/b1/b1/0', 'fromStart', ''),
          ('play/book/b1/b1', 'Part 1', ''),
          ('play/book/b1/b2', 'Part 2', ''),
          ('play/book/b1/b3', 'Part 3', ''),
        ],
      );
      expect(await ctx.play('play/book/b1'), ['b2', 'b3']);
      expect((await ctx.tree.play('play/book/b1')).from, isNull);
      expect((await ctx.tree.play('play/book/b1/b1/0')).from, Duration.zero);
      expect(await ctx.play('play/book/b1/b3'), ['b3']);
    });

    test('in one file have its chapters', () async {
      final file = newBookFile('b1', name: 'Tales', heard: 25, day: 1);
      final ctx = _Context([file]);
      ctx.server.answers['GET /Items/b1'] = {
        ...file,
        'Chapters': [
          for (final (index, name) in ['Dawn', 'Day', 'Dusk'].indexed)
            {'Name': name, 'StartPositionTicks': Duration(minutes: 20 * index).inTicks},
        ],
      };

      expect(await ctx.list('book/b1'), const [
        ('play/book/b1', 'goOn'),
        ('play/book/b1/b1/0', 'fromStart'),
        ('play/book/b1/b1/0', 'Dawn'),
        ('play/book/b1/b1/1200000', 'Day'),
        ('play/book/b1/b1/2400000', 'Dusk'),
      ]);
      expect((await ctx.tree.play('play/book/b1/b1/1200000')).from, const Duration(minutes: 20));
    });

    test('that nobody began and that have no parts can only be started', () async {
      final ctx = _Context([newBookFile('b1')]);

      expect(await ctx.list('book/b1'), [('play/book/b1/b1/0', 'fromStart')]);
    });

    test('of more files than fit show and play those around the place someone is at', () async {
      final ctx = _Context([
        for (var number = 1000; number < 1500; number++)
          newBookFile('b$number', name: 'Part $number', book: 'Tales', heard: number == 1400 ? 5 : 0, day: 1),
      ]);

      final entries = await ctx.tree.open('book/b1000');
      final MediaPlay(:items, :start) = await ctx.tree.play('play/book/b1000');

      expect((entries.length, entries.any((entry) => entry.id == 'play/book/b1000/b1400')), (mediaListLimit, true));
      expect((items.length, items[start].id), (queueLimit, 'b1400'));
    });

    test('that are gone say so', () {
      final ctx = _Context();

      expect(ctx.tree.open('book/b1'), _fails(MediaProblem.nothingHere));
      expect(ctx.tree.play('play/book/b1/b1'), _fails(MediaProblem.nothingHere));
    });
  });

  group('going on', () {
    test('takes up the last queue at its place', () async {
      final ctx = _Context([for (final name in 'abc'.split('')) aSong(name)])
        ..left(['song a', 'song b', 'song a', 'song c'], index: 2, position: const Duration(seconds: 40));

      final MediaPlay(:items, :start, :from) = await ctx.tree.play(MediaTree.goOn);

      expect((items.length, start, from), (4, 2, const Duration(seconds: 40)));
    });

    test('leaves out what is gone', () async {
      final ctx = _Context([aSong('b'), aSong('c')])..left(['song a', 'song b', 'song c'], index: 1);

      expect(await ctx.play(MediaTree.goOn), ['song b', 'song c']);
    });

    test('goes on in a book where the server knows someone to be', () async {
      final ctx = _Context([
        newBookFile('b1', book: 'Tales', isPlayed: true, day: 1),
        newBookFile('b2', book: 'Tales', heard: 9, day: 2),
      ])..left(['b1', 'b2'], type: 'AudioBook');

      final play = await ctx.tree.play(MediaTree.goOn);

      expect(_describe(play), ['b2']);
      expect(play.from, isNull);
    });

    test('without a queue is what was heard last, here or elsewhere', () async {
      final album = aSong('One', album: 'First', plays: 1, at: DateTime.utc(2026, 1, 5));
      final book = newBookFile('b1', heard: 9, day: 4);

      expect(await _Context([album, book]).play(MediaTree.goOn), ['song One']);
      expect(
        await _Context([
          album,
          {...book, ...newBookFile('b1', heard: 9, day: 6)},
        ]).play(MediaTree.goOn),
        ['b1'],
      );
    });

    test('is anything at all where nothing was ever heard, or it is gone', () async {
      for (final ctx in [
        _Context([aSong('One')]),
        _Context([aSong('One')])..left(['song Gone']),
      ]) {
        final play = await ctx.tree.play(MediaTree.goOn);

        expect(_describe(play), ['song One']);
        expect(play.isShuffled, isTrue);
      }
    });
  });

  group('asking', () {
    final items = [
      aSong('Night', id: 's1'),
      aSong('Day', id: 's2'),
      anAlbum('Nightfall', id: 'a1'),
      anArtist('Nightwish'),
      aSong('Storm', id: 's3', by: 'Nightwish'),
      newBookFile('b1', name: 'The Night Ferry', heard: 9),
    ];

    test('lists what goes by the name, by kind', () async {
      final ctx = _Context(items);

      final found = await ctx.tree.search('night');

      expect(
        [for (final entry in found) (entry.heading, entry.id, entry.opens)],
        const [
          ('songs', 'play/mix/s1', false),
          ('albums', 'play/album/a1', false),
          ('artists', 'artist/artist Nightwish', true),
          ('books', 'play/book/b1', false),
        ],
      );
    });

    test('for nothing shows what there is to go on with', () async {
      final ctx = _Context(items);

      expect(await ctx.tree.search(' '), await ctx.tree.open('home'));
    });

    test('says when nothing goes by that name', () async {
      final ctx = _Context(items);

      await expectLater(ctx.tree.search('dawn'), _fails(MediaProblem.nothingFound));
      await expectLater(ctx.tree.playWish(const MediaWish(words: 'dawn')), _fails(MediaProblem.nothingFound));
    });

    test('plays a song and what goes with it, and an artist mixed', () async {
      final ctx = _Context(items);

      expect((await ctx.tree.playWish(const MediaWish(words: 'night'))).items.map((item) => item.id), [
        's1',
        's2',
        's3',
      ]);
      final artist = await ctx.tree.playWish(const MediaWish(words: 'nightwish'));
      expect(_describe(artist), ['s3']);
      expect(artist.isShuffled, isTrue);
      expect(await ctx.tree.playWish(const MediaWish(words: 'the night ferry')).then(_describe), ['b1']);
    });

    test('for "play" alone goes on', () async {
      final ctx = _Context(items)..left(['s2'], position: const Duration(seconds: 5));

      final play = await ctx.tree.playWish(const MediaWish());

      expect(_describe(play), ['s2']);
      expect(play.from, const Duration(seconds: 5));
    });
  });

  group('when something is wrong', () {
    for (final (answer, problem) in const [
      (ServerUnreachable('away'), MediaProblem.serverAway),
      (401, MediaProblem.signedOut),
      (404, MediaProblem.nothingHere),
      (403, MediaProblem.failed),
      (500, MediaProblem.failed),
    ]) {
      test('$answer is said as ${problem.name}', () async {
        final ctx = _Context();
        ctx.server.answers['GET /Items'] = answer;

        await expectLater(ctx.tree.open('albums'), _fails(problem));
        await expectLater(ctx.tree.play('play/album/x'), _fails(problem));
        await expectLater(ctx.tree.search('x'), _fails(problem));
        await expectLater(ctx.tree.playWish(const MediaWish(words: 'x')), _fails(problem));
        expect(ctx.logger.errors, hasLength(problem == MediaProblem.failed ? 4 : 0));
      });
    }

    test('a server that does not answer in time is away', () async {
      final timers = HeldTimers();
      final ctx = _Context();
      ctx.server.answers['GET /Items'] = Completer<Object?>();

      final failure = timers.run(() => expectLater(ctx.tree.open('albums'), _fails(MediaProblem.serverAway)));
      await timers.elapse(mediaAnswerLimit);

      await failure;
    });

    test('a list that failed is asked for again', () async {
      final ctx = _Context([anAlbum('One')]);
      final answer = ctx.server.answers['GET /Items'];
      ctx.server.answers['GET /Items'] = 500;
      await expectLater(ctx.tree.open('albums'), _fails(MediaProblem.failed));

      ctx.server.answers['GET /Items'] = answer;

      expect(await ctx.tree.open('albums'), hasLength(1));
    });

    test('an ID that nobody knows leads nowhere', () async {
      final ctx = _Context(_collect(count: 1));

      for (final id in ['', 'x', 'x/y', 'x/y/z', 'albums/s', 'play/x', 'shuffle/book/b1']) {
        await expectLater(ctx.tree.open(id), _fails(MediaProblem.nothingHere), reason: id);
        await expectLater(ctx.tree.play(id), _fails(MediaProblem.nothingHere), reason: id);
      }
    });
  });

  group('what is on this device', () {
    final device = _Device({
      anAlbum('Album'): [aSong('One'), aSong('Two')],
      newBookFile('b1', name: 'Tales'): [newBookFile('b1', isPlayed: true, day: 1), newBookFile('b2')],
    });

    test('is the last place, and the first when the server is away', () async {
      final ctx = _Context(_collect(count: 1), device);
      ctx.tree.changes.listen(ctx.changes.add);
      expect((await ctx.tree.open('library')).last.id, 'onDevice');

      final answer = ctx.server.answers['GET /Items'];
      ctx.server.answers['GET /Items'] = const ServerUnreachable('away');
      await expectLater(ctx.tree.open('albums'), _fails(MediaProblem.serverAway));
      expect((await ctx.tree.open('library')).first.id, 'onDevice');
      expect((await ctx.tree.open('library')).first.id, 'onDevice');

      ctx.server.answers['GET /Items'] = answer;
      await ctx.tree.open('albums');
      expect((await ctx.tree.open('library')).last.id, 'onDevice');
      expect(ctx.changes, ['library', 'library']);
    });

    test('plays without a word to the server', () async {
      final ctx = _Context(const [], device);

      expect(await ctx.list('onDevice'), const [
        ('shuffle/onDevice', 'shuffle'),
        ('play/onDevice/album Album', 'Album'),
        ('play/onDevice/b1', 'Tales'),
      ]);
      expect(await ctx.play('play/onDevice/album Album'), ['song One', 'song Two']);
      expect(await ctx.play('play/onDevice/b1'), ['b2']);
      expect((await ctx.play('shuffle/onDevice')).toSet(), {'song One', 'song Two'});
      expect(ctx.server.requests, isEmpty);
    });

    group('has a book that goes on', () {
      late _Context ctx;
      setUp(() => ctx = _Context(const [], device));

      Future<void> check() async {
        ctx.left(['b2'], type: 'AudioBook');
        await ctx.memory.keepRecents(MediaRecents(books: [MediaTitle.of(BaseItemDto(newBookFile('b1')))]));
        expect([for (final entry in await ctx.tree.open('home')) entry.id], [MediaTree.goOn, 'play/book/b1']);
        expect(await ctx.play(MediaTree.goOn), ['b2']);
        expect(await ctx.play('play/book/b1'), ['b2']);
        expect(await ctx.play('play/book/b1/b1/0'), ['b1', 'b2']);
      }

      test('while the server is away', () async {
        ctx.server.answers['GET /Items'] = const ServerUnreachable('away');
        await check();
        await expectLater(ctx.play('play/book/b7'), _fails(MediaProblem.serverAway));
      });

      test('after a second of a server that says nothing', () async {
        final timers = HeldTimers();
        ctx
          ..server.answers['GET /Items'] = Completer<Object?>()
          ..left(['b2'], type: 'AudioBook');
        final play = timers.run(() => ctx.play(MediaTree.goOn));
        await timers.elapse(hereWait);
        expect(await play, ['b2']);
      });

      test('but where the server says, it is what the server has', () async {
        ctx.server.items.addAll([newBookFile('b1', name: 'Tales'), newBookFile('b3', heard: 5)]);
        expect(await ctx.play('play/book/b1'), ['b1']);
        expect(await ctx.play('play/book/b3'), ['b3']);
      });
    });

    test('is not there where nothing can be', () async {
      final ctx = _Context(_collect(count: 1));

      expect([for (final (id, _) in await ctx.list('library')) id], isNot(contains('onDevice')));
      await expectLater(ctx.tree.open('onDevice'), _fails(MediaProblem.nothingHere));
      await expectLater(ctx.tree.play('play/onDevice/x'), _fails(MediaProblem.nothingHere));
    });
  });
}

class _Device implements MediaOnDevice {
  _Device(this.titles);

  final Map<Map<String, Object?>, List<Map<String, Object?>>> titles;

  @override
  Future<List<BaseItemDto>> getTitles() async => [for (final title in titles.keys) BaseItemDto(title)];

  @override
  Future<List<BaseItemDto>> getSongs(String id) async => [
    for (final MapEntry(key: title, value: songs) in titles.entries)
      if (title['Id'] == id)
        for (final song in songs) BaseItemDto(song),
  ];
}
