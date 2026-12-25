import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'music_playback_test.dart' show MusicContext, newSong;

final _now = DateTime.utc(2026);

/// Someone who listens on this device, and what it remembers of that.
class _Context extends MusicContext {
  _Context({super.songs}) {
    memory.follow(player);
  }

  final store = MemoryStore();
  bool isKnown = true;
  late final memory = MediaMemory(
    store: store,
    accountId: 'a',
    isKnown: () => isKnown,
    isUnnoted: () => player.isUnnoted.value,
    now: () => _now,
  );

  /// What is there after the app was ended.
  MediaMemory get later => MediaMemory(
    store: store,
    accountId: 'a',
    isKnown: () => isKnown,
    isUnnoted: () => player.isUnnoted.value,
    now: () => _now,
  );

  Future<void> hearUntil(Duration place) async {
    device.current.position = place;
    await player.tick();
  }
}

BaseItemDto _playlist(int number) =>
    BaseItemDto({'Id': 'l$number', 'Name': 'List $number', 'Type': 'Playlist', 'MediaType': 'Audio'});

void main() {
  test('nothing was heard at first', () {
    final MediaMemory(:last, :recents, :playlists) = _Context().memory;

    expect((last.value, recents), (null, null));
    expect(playlists, isEmpty);
  });

  group('what was on', () {
    test('is there after a restart, with its place', () async {
      final ctx = _Context();
      await ctx.player.playAll(ctx.songs, start: 2);
      await ctx.hearUntil(const Duration(seconds: 40));

      final LastQueue(:title, :left, :isBook) = ctx.later.last.value!;
      expect((title.id, title.name, isBook), ('s3', 'Song 3', false));
      expect(left.itemIds, ['s1', 's2', 's3', 's4']);
      expect((left.index, left.position), (2, const Duration(seconds: 40)));
    });

    test('is not written at every tick', () async {
      final ctx = _Context();
      await ctx.player.playAll(ctx.songs);
      await ctx.hearUntil(const Duration(seconds: 10));
      final kept = ctx.store.values['a/heard/queue'];

      await ctx.hearUntil(const Duration(seconds: 20));

      expect(ctx.store.values['a/heard/queue'], kept);
    });

    test('is written when someone pauses', () async {
      final ctx = _Context();
      await ctx.player.playAll(ctx.songs);
      await ctx.hearUntil(const Duration(seconds: 10));

      await ctx.player.pause();

      expect(ctx.later.last.value!.left.position, const Duration(seconds: 10));
    });

    test('follows the queue', () async {
      final ctx = _Context();
      await ctx.player.playAll([ctx.songs.first]);
      ctx.queue.add([ctx.songs[1]]);

      expect(ctx.later.last.value!.left.itemIds, ['s1', 's2']);
      await ctx.finishSong();

      expect(ctx.later.last.value!.title.id, 's2');
    });

    test('is the next song at once when someone passes over one', () async {
      final ctx = _Context();
      final kept = <(String, int, Duration)>[];
      ctx.memory.last.listen((queue) {
        kept.add((queue!.title.id, queue.left.index, queue.left.position));
      });
      await ctx.player.playAll(ctx.songs);
      await ctx.hearUntil(const Duration(seconds: 10));
      for (var skip = 0; skip < 2; skip++) {
        await ctx.player.next();
        await ctx.hearUntil(const Duration(seconds: 10));
      }

      expect(kept, const [('s1', 0, Duration.zero), ('s2', 1, Duration.zero), ('s3', 2, Duration.zero)]);
    });

    test('stays when someone stops', () async {
      final ctx = _Context();
      await ctx.player.playAll(ctx.songs, start: 1);
      await ctx.hearUntil(const Duration(seconds: 12));

      await ctx.player.stop();

      final LastQueue(:title, :left) = ctx.later.last.value!;
      expect((title.id, left.index, left.position), ('s2', 1, const Duration(seconds: 12)));
    });

    test('begins anew after its end', () async {
      final ctx = _Context(songs: 2);
      await ctx.player.playAll(ctx.songs);
      await ctx.finishSong();
      await ctx.finishSong();

      final Halfway(:itemIds, :index, :position) = ctx.later.last.value!.left;
      expect(itemIds, ['s1', 's2']);
      expect((index, position), (0, Duration.zero));
    });

    test('is nothing after the end of a book', () async {
      final ctx = _Context(songs: 0)..addSong(newSong(1, extra: {'Type': 'AudioBook'}));
      await ctx.player.playAll(ctx.songs);
      expect(ctx.memory.last.value!.isBook, isTrue);

      await ctx.finishSong();

      expect(ctx.later.last.value, isNull);
    });

    test('is not a video', () async {
      final ctx = _Context(songs: 1)..addSong(newSong(2, extra: {'Type': 'Movie', 'MediaType': 'Video'}));
      await ctx.player.playAll([ctx.songs.first]);
      await ctx.player.playAll([ctx.songs.last]);
      await ctx.player.stop();

      expect(ctx.later.last.value!.title.id, 's1');
    });

    test('is over when a film ends that lost its picture on the way', () async {
      final ctx = _Context(songs: 0)..addSong(newSong(1, extra: {'Type': 'Movie', 'MediaType': 'Video'}));
      await ctx.player.playAll(ctx.songs);
      ctx.player.hidePicture();
      await ctx.hearUntil(const Duration(seconds: 40));
      expect(ctx.memory.last.value!.left.position, const Duration(seconds: 40));

      await ctx.finishSong();

      expect(ctx.later.last.value!.left.position, Duration.zero);
    });

    group('in a film of several files', () {
      Future<_Context> listen() async {
        final ctx = _Context(songs: 0)
          ..addSong(newSong(1, extra: {'Type': 'Movie', 'PartCount': 2}))
          ..addSong(newSong(2, extra: {'Type': 'Video'}))
          ..addSong(newSong(3, extra: {'Type': 'Movie'}));
        ctx.server.answers['GET /Videos/s1/AdditionalParts'] = {
          'Items': [ctx.songs[1].json],
        };
        await ctx.player.playAll([ctx.songs.first, ctx.songs.last]);
        await pumpEventQueue();
        return ctx;
      }

      (String, int, String?, Duration) read(_Context ctx) {
        final Halfway(:itemIds, :index, :partId, :position) = ctx.later.last.value!.left;
        return (itemIds.join(' '), index, partId, position);
      }

      test('is the file that someone stopped in', () async {
        final ctx = await listen();
        await ctx.finishSong();
        await ctx.hearUntil(const Duration(seconds: 12));

        await ctx.player.stop();

        expect(read(ctx), ('s1 s3', 0, 's2', const Duration(seconds: 12)));
      });

      test('is the next file after the end of one, and then the next film', () async {
        final ctx = await listen();
        await ctx.hearUntil(ctx.player.playback.state.value.duration * 0.99);
        await ctx.player.stop();
        expect(read(ctx), ('s1 s3', 0, 's2', Duration.zero));

        final other = await listen();
        await other.finishSong();
        await other.hearUntil(other.player.playback.state.value.duration * 0.99);
        await other.player.stop();
        expect(read(other), ('s1 s3', 1, null, Duration.zero));
      });
    });

    test('is not what someone hears without a note', () async {
      final ctx = _Context();
      await ctx.player.playAll([ctx.songs.first]);
      ctx.player.isUnnoted.value = true;
      await ctx.player.playAll([ctx.songs.last]);
      await ctx.player.stop();

      expect(ctx.later.last.value!.title.id, 's1');
    });

    test('is forgotten when it makes no sense', () {
      for (final kept in ['{', '[]', '{"title": {}, "left": {}}']) {
        final ctx = _Context()..store.values['a/heard/queue'] = kept;

        expect(ctx.memory.last.value, isNull, reason: kept);
      }
    });
  });

  group('playlists', () {
    test('come with the last one first, and once', () async {
      final ctx = _Context();
      for (final number in [1, 2, 1]) {
        await ctx.memory.notePlaylist(_playlist(number));
      }

      expect([for (final list in ctx.later.playlists) (list.id, list.name)], [('l1', 'List 1'), ('l2', 'List 2')]);
      expect(ctx.later.playlists.first.playedAt, _now);
    });

    test('are not kept without end', () async {
      final ctx = _Context();
      for (var number = 0; number <= mediaRecentLimit; number++) {
        await ctx.memory.notePlaylist(_playlist(number));
      }

      expect(ctx.memory.playlists, hasLength(mediaRecentLimit));
      expect(ctx.memory.playlists.last.id, 'l1');
    });

    test('are not kept while nothing is noted', () async {
      final ctx = _Context()..player.isUnnoted.value = true;
      await ctx.memory.notePlaylist(_playlist(1));
      expect(ctx.memory.playlists, isEmpty);

      ctx.player.isUnnoted.value = false;
      await ctx.memory.notePlaylist(_playlist(2));

      expect(ctx.memory.playlists.single.id, 'l2');
    });
  });

  test('what the server told comes back as it was', () async {
    final ctx = _Context();
    final album = MediaTitle(
      id: 'a1',
      type: BaseItemKind.musicAlbum,
      name: 'Album',
      detail: 'Someone',
      picture: const Artwork(itemId: 'a1', type: ImageType.primary, tag: 't'),
      playedAt: _now,
    );
    const book = MediaTitle(id: 'b1', type: BaseItemKind.audioBook, name: 'Book', progress: 0.25);

    await ctx.memory.keepRecents(
      MediaRecents(hasSongs: true, hasFavorites: true, song: album, books: const [book], lists: [album]),
    );

    final MediaRecents(:hasSongs, :hasFavorites, :song, :books, :lists) = ctx.later.recents!;
    expect((hasSongs, hasFavorites, song?.id), (true, true, 'a1'));
    expect((books.single.name, books.single.type, books.single.progress), ('Book', BaseItemKind.audioBook, 0.25));
    expect((lists.single.detail, lists.single.playedAt, lists.single.picture), ('Someone', _now, album.picture));
  });

  test('nothing comes back to a device that someone left', () async {
    final ctx = _Context()..isKnown = false;
    await ctx.player.playAll(ctx.songs);
    await ctx.memory.notePlaylist(_playlist(1));
    await ctx.memory.keepRecents(const MediaRecents());

    expect(ctx.store.values, isEmpty);
  });
}
