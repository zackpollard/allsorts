@Tags(['live'])
library;

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_music.dart' show newVideos;
import 'live.dart';

/// What of the tree a server fills. Changes nothing there.
void main() => withServer('media', (find) {
  late MediaTree tree;
  setUp(() {
    final LiveContext(:client, :library, :logger, :store, :user) = find();
    final accountId = user.id!;
    tree = MediaTree(
      client: client,
      library: library,
      music: Music(client: client, library: library, logger: logger, store: store, accountId: accountId),
      videos: newVideos(client: client, library: library, userId: accountId),
      memory: MediaMemory(
        store: store,
        accountId: accountId,
        isKnown: () => true,
        isUnnoted: () => false,
        now: DateTime.now,
      ),
      say: (word) => word.name,
      logger: logger,
      now: DateTime.now,
    );
  });

  /// Null, and a skipped test, where the server has nothing of this.
  Future<List<MediaEntry>?> open(String id) async {
    try {
      return await tree.open(id);
    } on MediaException catch (error) {
      expect(error.problem, MediaProblem.nothingHere);
      markTestSkipped('This server has nothing in $id');
      return null;
    }
  }

  for (final id in [
    'albums',
    'artists',
    'genres',
    'playlists',
    'books',
    'favorites',
    'home',
    'films',
    'series',
    'videos',
    'watch',
  ]) {
    test('$id open and play to the end', () async {
      final entries = await open(id);
      for (final entry in entries == null ? const <MediaEntry>[] : [entries.first, entries.last]) {
        var last = entry;
        while (last.opens) {
          final inner = await tree.open(last.id);
          expect(inner.length, inInclusiveRange(1, mediaListLimit));
          last = inner.last;
        }
        final play = await tree.play(last.id);

        expect(play.items.length, inInclusiveRange(1, queueLimit), reason: last.id);
        expect(play.items.map((item) => item.isHeard), everyElement(isTrue));
      }
    });
  }

  test('everything of a long list is under its letters, once', () async {
    final entries = await open('albums');
    if (entries == null) {
      return;
    }

    final parts = entries.first.opens ? [for (final entry in entries) await tree.open(entry.id)] : [entries];
    final albums = await find().client.library.getItems(
      recursive: true,
      includeItemTypes: const [BaseItemKind.musicAlbum],
      limit: 1,
    );
    expect([for (final part in parts) ...part.map((entry) => entry.id)].toSet(), hasLength(albums.totalRecordCount));
  });

  test('an album is found by its name, however it is said', () async {
    final entries = await open('albums');
    if (entries == null) {
      return;
    }

    final album = entries.first.opens ? (await tree.open(entries.first.id)).first : entries.first;
    final play = await tree.playWish(MediaWish(words: album.title.toUpperCase(), album: album.title));

    expect(play.items.first.albumId, album.id.split('/').last);
    expect((await tree.search(album.title)).map((entry) => entry.id), contains(album.id));
  });

  test('songs are found by what is heard of their names, however "and" is written', () async {
    final songs = await find().client.library.getItems(
      recursive: true,
      includeItemTypes: const [BaseItemKind.audio],
      limit: 1000,
    );
    String say(String name) => name.contains('&') ? spokenName(name) : spokenName(name).replaceAll(' and ', ' & ');
    final names = {
      for (final item in songs.items)
        if (say(item.name!) != plainName(item.name!) && say(item.name!).contains(' ')) item.name!,
    };
    if (names.isEmpty) {
      markTestSkipped('Every song here is called what one says');
      return;
    }

    for (final name in names.take(20)) {
      final play = await tree.playWish(MediaWish(words: say(name), song: say(name)));
      expect(spokenName(play.items.first.name!), spokenName(name), reason: name);
    }
  });

  test('nothing is found for words that nobody has', () {
    expect(
      tree.playWish(const MediaWish(words: 'xqzzt vrrk')),
      throwsA(isA<MediaException>().having((error) => error.problem, 'problem', MediaProblem.nothingFound)),
    );
  });
});
