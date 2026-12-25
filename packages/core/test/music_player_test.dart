import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_time.dart';
import 'fakes.dart';
import 'library_test.dart' show newPage;
import 'music_playback_test.dart' show MusicContext, newSong;
import 'playback_director_test.dart' show FakeDirector;

const _album = BaseItemDto({'Id': 'al1', 'Type': 'MusicAlbum'});
const _artist = BaseItemDto({'Id': 'a1', 'Type': 'MusicArtist'});

class _Context extends MusicContext {
  _Context({super.songs}) {
    server.answers['GET /Items'] = newPage([for (final song in songs) song.json]);
    sut.notices.listen(notices.add);
  }

  final events = StreamController<ServerEvent>.broadcast(sync: true);
  late final sut = MusicPlayer(
    player: player,
    library: library,
    music: Music(client: client, library: library, logger: logger, store: MemoryStore(), accountId: 'p'),
    events: events.stream,
    logger: logger,
    random: Random(1),
  );

  final notices = <MusicNotice>[];

  void tellMarks(Map<String, bool> favorites) => events.add(newMarks(favorites));
}

ServerEvent newMarks(Map<String, bool> favorites) => ServerEvent(SessionMessageType.userDataChanged, {
  'UserDataList': [
    for (final MapEntry(key: id, value: isFavorite) in favorites.entries) {'ItemId': id, 'IsFavorite': isFavorite},
  ],
});

/// A list on a server with [total] songs, `s1` first. A page can get lost as often as [losing] says, by its number.
PagedList<BaseItemDto> _newList(
  int total, {
  Map<int, int> losing = const {},
  Exception failure = const ServerUnreachable(''),
  Completer<void>? hold,
}) {
  final losses = {...losing};
  return PagedList(
    pageSize: pageSize,
    load: (start, limit) async {
      await hold?.future;
      final page = start ~/ limit;
      final left = losses[page] ?? 0;
      if (left > 0) {
        losses[page] = left - 1;
        throw failure;
      }

      final last = min(start + limit, total);
      return (items: [for (var i = start; i < last; i++) BaseItemDto(newSong(i + 1))], total: total);
    },
  );
}

void main() {
  group('song', () {
    test('is what plays, and nothing once it is over', () async {
      final ctx = _Context(songs: 2);
      final seen = <String?>[];
      ctx.sut.song.listen((song) => seen.add(song?.id));

      await ctx.sut.playAll(ctx.songs);
      await ctx.finishSong();
      await ctx.finishSong();

      expect(seen.toSet().toList(), ['s1', 's2', null]);
      expect(ctx.sut.starts.value, 1);
    });

    test('is nothing during a video', () async {
      final ctx = _Context(songs: 1)..addSong(newSong(9, extra: {'Type': 'Movie', 'MediaType': 'Video'}));

      await ctx.sut.playAll([ctx.songs.first]);
      await ctx.player.play(ctx.songs.last);

      expect(ctx.sut.song.value, isNull);
    });

    test('starts afresh with another album, also while one plays', () async {
      final ctx = _Context();
      await ctx.sut.playAll([ctx.songs[0], ctx.songs[1]]);

      await ctx.player.next();
      expect(ctx.sut.starts.value, 1);
      await ctx.sut.playAll([ctx.songs[1], ctx.songs[2]]);

      expect(ctx.sut.starts.value, 2);
    });
  });

  group('play', () {
    test('takes the songs of an album in order', () async {
      final ctx = _Context();

      await ctx.sut.play(_album);

      expect(ctx.queued, ['s1', 's2', 's3', 's4']);
      expect(ctx.playing, 's1');
    });

    test('mixes an album itself, so that its order comes back', () async {
      final ctx = _Context();

      await ctx.sut.play(_album, isShuffled: true);
      expect(ctx.queue.state.value.order, PlaybackOrder.shuffle);
      expect(ctx.server.to('/Items').single.uri.queryParameters['sortBy'], isNot('Random'));
      ctx.queue.setOrder(PlaybackOrder.defaultValue);

      expect(ctx.queued, ['s1', 's2', 's3', 's4']);
    });

    test('leaves mixing an artist to the server, who may have thousands of songs', () async {
      final ctx = _Context();

      await ctx.sut.play(_artist, isShuffled: true);

      expect(ctx.server.to('/Items').single.uri.queryParameters['sortBy'], 'Random');
      expect(ctx.queue.state.value.order, PlaybackOrder.shuffle);
    });

    test('leaves mixing a playlist to the server too when it does not fit in the queue', () async {
      final ctx = _Context();
      ctx.server.answers['GET /Playlists/pl1/Items'] = newPage([
        for (var number = 1; number <= queueLimit; number++) newSong(number),
      ]);

      await ctx.sut.play(const BaseItemDto({'Id': 'pl1', 'Type': 'Playlist', 'MediaType': 'Audio'}), isShuffled: true);

      final query = ctx.server.to('/Items').single.uri.queryParameters;
      expect((query['parentId'], query['sortBy']), ('pl1', 'Random'));
      expect(ctx.queued, hasLength(4), reason: 'what the server picked from all of it');
      expect(ctx.queue.state.value.order, PlaybackOrder.shuffle);
    });

    test('says so when there is nothing, and leaves the music on', () async {
      final ctx = _Context();
      await ctx.sut.playAll(ctx.songs);
      ctx.server.answers['GET /Items'] = newPage(const []);

      await ctx.sut.play(_album);

      expect(ctx.notices, [MusicNotice.nothingToPlay]);
      expect(ctx.playing, 's1');
      expect(ctx.sut.isFetching.value, isFalse);
    });

    test('says so when the server cannot be reached', () async {
      final ctx = _Context();
      ctx.server.answers['GET /Items'] = const ServerUnreachable('');

      await ctx.sut.play(_album);

      expect(ctx.notices, [MusicNotice.failed]);
      expect(ctx.player.isIdle, isTrue);
    });

    test('drops songs that arrive after something else was chosen', () async {
      final ctx = _Context();
      final late = Completer<Object?>();
      ctx.server.answers['GET /Items'] = late;

      final first = ctx.sut.play(_album);
      expect(ctx.sut.isFetching.value, isTrue);
      await ctx.sut.playAll([ctx.songs.last]);
      late.complete(newPage([ctx.songs.first.json]));
      await first;

      expect(ctx.queued, ['s4']);
      expect(ctx.sut.isFetching.value, isFalse);
    });
  });

  group('songs that arrive late are dropped when meanwhile', () {
    for (final (name, act, playing) in <(String, Future<void> Function(_Context), String?)>[
      ('a video was started', (ctx) => ctx.player.play(ctx.songs.last), 's9'),
      ('something heard was started elsewhere', (ctx) => ctx.player.playAll([ctx.songs[1]]), 's2'),
      ('someone stopped', (ctx) => ctx.player.stop(), null),
      ('someone else signed in', (ctx) => ctx.player.close(), null),
    ]) {
      test(name, () async {
        final ctx = _Context()..addSong(newSong(9, extra: {'Type': 'Movie', 'MediaType': 'Video'}));
        final late = Completer<Object?>();
        ctx.server.answers['GET /Items'] = late;

        final first = ctx.sut.play(_album);
        await act(ctx);
        expect(ctx.sut.isFetching.value, isFalse);
        late.complete(newPage([ctx.songs.first.json]));
        await first;

        expect(ctx.playing, playing);
        expect(ctx.device.sessions, hasLength(playing == null ? 0 : 1));
      });
    }

    test('but not when the music before them came to its end', () async {
      final ctx = _Context();
      await ctx.sut.playAll([ctx.songs[1]]);
      final late = Completer<Object?>();
      ctx.server.answers['GET /Items'] = late;

      final next = ctx.sut.play(_album);
      await ctx.finishSong();
      late.complete(newPage([ctx.songs.first.json]));
      await next;

      expect(ctx.playing, 's1');
    });
  });

  test('playMix plays what the server mixed', () async {
    final ctx = _Context();
    ctx.server.answers['GET /Items/s2/InstantMix'] = newPage([ctx.songs[1].json, ctx.songs[3].json]);

    await ctx.sut.playMix(ctx.songs[1]);

    expect(ctx.queued, ['s2', 's4']);
  });

  group('playFrom', () {
    test('starts at once and fills the queue with what comes after', () async {
      final ctx = _Context(songs: 0)..addSong(newSong(130));
      final list = _newList(20000);
      await list.ensure(129);

      await ctx.sut.playFrom(list, 129);

      final entries = ctx.queue.state.value.entries;
      expect(ctx.playing, 's130');
      expect(entries.first.item.id, 's121', reason: 'songs before it that are here');
      expect(entries, hasLength(queueLimit));
      expect(entries.last.item.id, 's${120 + queueLimit}');
    });

    test('ends where the list ends', () async {
      final ctx = _Context();
      final list = _newList(4);
      await list.ensure(0);

      await ctx.sut.playFrom(list, 2);

      expect(ctx.queued, ['s1', 's2', 's3', 's4']);
      expect(ctx.playing, 's3');
    });

    test('asks again for songs that got lost on the way', () async {
      final time = FakeTime();
      await time.run(() async {
        final ctx = _Context(songs: 1);
        final list = _newList(20000, losing: {1: 9, 3: 1});
        await list.ensure(0);

        unawaited(ctx.sut.playFrom(list, 0));
        await time.pass(const Duration(minutes: 5));

        expect(ctx.queued, [for (var i = 1; i <= queueLimit; i++) 's$i']);
      });
    });

    test('goes on when the songs that are there are marked meanwhile', () async {
      final time = FakeTime();
      await time.run(() async {
        final ctx = _Context(songs: 1);
        final list = _newList(pageSize * 2, losing: {1: 1});
        await list.ensure(0);

        unawaited(ctx.sut.playFrom(list, 0));
        await time.pass(Duration.zero);
        ctx.tellMarks({for (final id in ctx.queued) id!: true});
        await time.pass(const Duration(minutes: 1));

        expect(ctx.queued, hasLength(pageSize * 2));
      });
    });

    test('goes on with what there is when the server does not want to say more', () async {
      final ctx = _Context(songs: 1);
      final list = _newList(20000, losing: {1: 1}, failure: const RequestRejected(500, ''));
      await list.ensure(0);

      await ctx.sut.playFrom(list, 0);

      expect(ctx.queued, hasLength(pageSize));
      expect(ctx.playing, 's1');
    });

    test('waits for a song that is still loading', () async {
      final ctx = _Context(songs: 0)..addSong(newSong(130));
      final hold = Completer<void>();
      final list = _newList(20000, hold: hold);

      final starting = ctx.sut.playFrom(list, 129);
      expect(ctx.sut.isFetching.value, isTrue);
      hold.complete();
      await starting;

      expect(ctx.playing, 's130');
      expect(ctx.queue.state.value.entries, hasLength(queueLimit));
    });

    test('says so when the song cannot be loaded', () async {
      final ctx = _Context();

      await ctx.sut.playFrom(_newList(20000, losing: {2: 1}), 129);

      expect(ctx.notices, [MusicNotice.failed]);
      expect((ctx.player.isIdle, ctx.sut.isFetching.value), (true, false));
    });

    test('adds no more once the queue was cleared', () async {
      final ctx = _Context(songs: 1);
      final list = _newList(20000);
      await list.ensure(0);

      final starting = ctx.sut.playFrom(list, 0);
      ctx.queue
        ..keepCurrent()
        ..add([
          const BaseItemDto({'Id': 'mine'}),
        ]);
      await starting;

      expect(ctx.queued, ['s1', 'mine']);
    });

    test('mixes what comes later into a queue that was shuffled meanwhile', () async {
      final ctx = _Context(songs: 1);
      final list = _newList(20000);
      await list.ensure(0);

      final starting = ctx.sut.playFrom(list, 0);
      ctx.queue.setOrder(PlaybackOrder.shuffle);
      await starting;

      final numbers = [for (final id in ctx.queued) int.parse(id!.substring(1))];
      expect(numbers.first, 1);
      expect(numbers.take(pageSize).where((number) => number > pageSize), isNotEmpty);
      ctx.queue.setOrder(PlaybackOrder.defaultValue);
      expect(ctx.queued, [for (var i = 1; i <= queueLimit; i++) 's$i']);
    });

    test('sends another device all of it at once', () async {
      final ctx = _Context(songs: 1);
      final director = FakeDirector();
      ctx.player.director = director;
      final list = _newList(100);
      await list.ensure(0);

      await ctx.sut.playFrom(list, 20);

      expect(director.log, [
        'play ${[for (var i = 1; i <= 100; i++) 's$i'].join(',')} at 20 from 0',
      ]);
    });

    test('adds nothing to a queue that was started meanwhile', () async {
      final ctx = _Context();
      final list = _newList(20000);
      await list.ensure(0);

      final first = ctx.sut.playFrom(list, 0);
      await ctx.sut.playAll([ctx.songs[1]]);
      await first;

      expect(ctx.queued, ['s2']);
    });
  });

  test('playShuffled keeps to what the list is narrowed down to', () async {
    final ctx = _Context();

    await ctx.sut.playShuffled(
      const MusicQuery(
        MusicKind.songs,
        parentId: 'v1',
        choices: FilterChoices({
          FilterGroup.genres: {'Rock'},
        }),
      ),
    );

    final query = ctx.server.to('/Items').single.uri.queryParameters;
    expect((query['sortBy'], query['genres'], query['parentId']), ('Random', 'Rock', 'v1'));
    expect(ctx.queue.state.value.order, PlaybackOrder.shuffle);
  });

  group('addToQueue', () {
    for (final (isNext, expected, notice) in [
      (true, ['s1', 's9', 's2'], MusicNotice.playsNext),
      (false, ['s1', 's2', 's9'], MusicNotice.queued),
    ]) {
      test(isNext ? 'puts songs right after this one' : 'puts songs at the end', () async {
        final ctx = _Context(songs: 2);
        await ctx.sut.playAll(ctx.songs);

        await ctx.sut.addToQueue(BaseItemDto(newSong(9)), isNext: isNext);

        expect(ctx.queued, expected);
        expect(ctx.notices, [notice]);
      });
    }

    test('takes an audiobook with the files after it', () async {
      final ctx = _Context(songs: 1);
      Map<String, Object?> file(int number) =>
          newSong(number, extra: {'Type': 'AudioBook', 'Album': 'The Lighthouse', 'ParentId': 'folder'});
      ctx.server.answers['GET /Items'] = newPage([file(7), file(8), file(9)]);
      await ctx.sut.playAll(ctx.songs);

      await ctx.sut.addToQueue(BaseItemDto(file(8)));

      expect(ctx.queued, ['s1', 's8', 's9']);
      expect(ctx.notices, [MusicNotice.queued]);
    });

    for (final (what, isLate) in [('before it was added', false), ('while it was being fetched', true)]) {
      test('an audiobook goes on where it was left when the music ended $what', () async {
        const place = Duration(minutes: 3);
        final ctx = _Context(songs: 1);
        final book = newSong(
          8,
          extra: {
            'Type': 'AudioBook',
            'Album': 'The Lighthouse',
            'ParentId': 'folder',
            'UserData': {'PlaybackPositionTicks': place.inTicks},
          },
        );
        ctx.addSong(book);
        final following = Completer<Object?>();
        ctx.server.answers['GET /Items'] = following;
        await ctx.sut.playAll([ctx.songs.first]);

        if (!isLate) {
          await ctx.finishSong();
        }
        final adding = ctx.sut.addToQueue(BaseItemDto(book));
        if (isLate) {
          await ctx.finishSong();
        }
        following.complete(newPage([book]));
        await adding;

        expect((ctx.playing, ctx.player.playback.position.value), ('s8', place));
      });
    }

    test('starts nothing when a video was started before the songs came', () async {
      final ctx = _Context()..addSong(newSong(9, extra: {'Type': 'Movie', 'MediaType': 'Video'}));
      await ctx.sut.playAll([ctx.songs[1]]);
      final late = Completer<Object?>();
      ctx.server.answers['GET /Items'] = late;

      final adding = ctx.sut.addToQueue(_album);
      await ctx.player.play(ctx.songs.last);
      late.complete(newPage([ctx.songs.first.json]));
      await adding;

      expect(ctx.playing, 's9');
    });

    test('plays when nothing does', () async {
      final ctx = _Context();

      await ctx.sut.addToQueue(ctx.songs[2]);

      expect(ctx.playing, 's3');
      expect(ctx.notices, isEmpty);
    });
  });

  test('says once that the music stopped by itself, and again when another try fails', () async {
    final ctx = _Context(songs: 3);
    ctx.server.answers['POST /Items/s1/PlaybackInfo'] = 500;
    ctx.server.answers['POST /Items/s2/PlaybackInfo'] = 500;

    await ctx.sut.playAll(ctx.songs.sublist(0, 2));
    await pumpEventQueue();
    expect(ctx.playing, 's2', reason: 'the first one was only passed over');
    expect(ctx.notices, [MusicNotice.stopped]);

    await ctx.sut.togglePause();
    await pumpEventQueue();
    expect(ctx.notices, [MusicNotice.stopped, MusicNotice.stopped]);

    await ctx.player.stop();
    expect(ctx.notices, hasLength(2));
  });

  test('togglePause tries again after a failure', () async {
    final ctx = _Context(songs: 1);
    ctx.server.answers['GET /Items/s1'] = const ServerUnreachable('');
    await ctx.sut.playAll(ctx.songs);
    expect(ctx.sut.hasFailed, isTrue);

    ctx.server.answers['GET /Items/s1'] = ctx.songs.single.json;
    await ctx.sut.togglePause();
    expect(ctx.sut.isOn, isTrue);
    await ctx.sut.togglePause();

    expect(ctx.sut.isOn, isFalse);
  });

  test('isOn while there is a sound or will be in a moment', () async {
    final ctx = _Context(songs: 1);
    expect(ctx.sut.isOn, isFalse);
    await ctx.sut.playAll(ctx.songs);
    expect(ctx.sut.isOn, isTrue);

    await ctx.sut.togglePause();

    expect(ctx.sut.isOn, isFalse);
  });

  test('is off while the device takes the sound away, and goes on where the device says so', () async {
    final ctx = _Context(songs: 1);
    await ctx.sut.playAll(ctx.songs);

    ctx.device.current.emit(const PlayerInterrupted());
    expect(ctx.sut.isOn, isFalse);
    ctx.device.current.emit(const PlayerReleased());

    expect(ctx.sut.isOn, isTrue);
  });

  for (final (what, change) in <(String, Future<void> Function(_Context ctx))>[
    ('was paused by someone', (ctx) => ctx.player.pause()),
    ('was opened again', (ctx) => ctx.player.setQuality(const Quality.upTo(128000))),
  ]) {
    test('stays off when it $what before the device gives the sound back', () async {
      final ctx = _Context(songs: 1);
      await ctx.sut.playAll(ctx.songs);
      ctx.device.current.emit(const PlayerInterrupted());

      await change(ctx);
      await pumpEventQueue();
      ctx.device.current.emit(const PlayerReleased());
      await pumpEventQueue();

      expect(ctx.sut.isOn, isFalse);
      expect(ctx.player.playback.state.value.phase, PlaybackPhase.paused);
    });
  }

  group('favourite', () {
    test('shows at once', () async {
      final ctx = _Context(songs: 1);
      ctx.server.answers['POST /UserFavoriteItems/s1'] = {'IsFavorite': true};
      await ctx.sut.playAll(ctx.songs);

      final marking = ctx.sut.toggleFavorite();
      expect(ctx.sut.song.value!.isFavorite, isTrue);
      await marking;

      expect(ctx.sut.song.value!.isFavorite, isTrue);
    });

    test('is taken back when the server says no', () async {
      final ctx = _Context(songs: 1);
      ctx.server.answers['POST /UserFavoriteItems/s1'] = 500;
      await ctx.sut.playAll(ctx.songs);

      await ctx.sut.toggleFavorite();

      expect(ctx.sut.song.value!.isFavorite, isFalse);
      expect(ctx.notices, [MusicNotice.failed]);
    });

    test('follows other devices', () async {
      final ctx = _Context(songs: 1);
      await ctx.sut.playAll(ctx.songs);

      ctx.tellMarks({'s9': false, 's1': true});

      expect(ctx.sut.song.value!.isFavorite, isTrue);
    });

    test('shows in the queue, and only that one is taken back when the server says no', () async {
      final ctx = _Context(songs: 3);
      final refused = Completer<Object?>();
      ctx.server.answers['POST /UserFavoriteItems/s2'] = refused;
      ctx.server.answers['POST /UserFavoriteItems/s3'] = {'IsFavorite': true};
      List<bool> marks() => [for (final entry in ctx.player.queue.state.value.entries) entry.item.isFavorite];
      await ctx.sut.playAll(ctx.songs);

      final marking = ctx.sut.toggleFavorite(ctx.songs[1]);
      await ctx.sut.toggleFavorite(ctx.songs[2]);
      expect(marks(), [false, true, true]);
      refused.completeError(const RequestRejected(500, ''));
      await marking;
      ctx.tellMarks({'s1': true});

      expect(marks(), [true, false, true]);
      expect(ctx.sut.song.value!.isFavorite, isTrue);
    });
  });

  test('isOwnEcho lets through how far someone is in an audiobook', () async {
    final ctx = _Context(songs: 0)..addSong(newSong(1, extra: {'Type': 'AudioBook'}));
    await ctx.sut.playAll(ctx.songs);

    expect(ctx.sut.isOwnEcho(newMarks({'s1': false})), isFalse);
  });

  group('lyrics', () {
    Map<String, Object?> newWords(String text) => {
      'Lyrics': [
        {'Text': text},
      ],
    };

    test('come with the song and go with it', () async {
      final ctx = _Context(songs: 0)
        ..addSong(newSong(1, extra: {'HasLyrics': true}))
        ..addSong(newSong(2));
      ctx.server.answers['GET /Audio/s1/Lyrics'] = newWords('la');

      await ctx.sut.playAll(ctx.songs);
      await pumpEventQueue();
      expect(ctx.sut.lyrics.value!.verses.single.text, 'la');
      expect(ctx.server.to('/Audio/s1/Lyrics'), hasLength(1));
      await ctx.player.next();

      expect(ctx.sut.lyrics.value, isNull);
      expect(ctx.server.to('/Audio/s2/Lyrics'), isEmpty);
    });

    test('that arrive late are not shown under the next song', () async {
      final ctx = _Context(songs: 0)
        ..addSong(newSong(1, extra: {'HasLyrics': true}))
        ..addSong(newSong(2));
      final late = Completer<Object?>();
      ctx.server.answers['GET /Audio/s1/Lyrics'] = late;
      await ctx.sut.playAll(ctx.songs);

      await ctx.player.next();
      late.complete(newWords('la'));
      await pumpEventQueue();

      expect(ctx.sut.lyrics.value, isNull);
    });

    test('that fail are only noted', () async {
      final ctx = _Context(songs: 0)..addSong(newSong(1, extra: {'HasLyrics': true}));
      ctx.server.answers['GET /Audio/s1/Lyrics'] = 500;

      await ctx.sut.playAll(ctx.songs);
      await pumpEventQueue();

      expect(ctx.sut.lyrics.value, isNull);
      expect(ctx.sut.song.value!.hasLyrics, isFalse);
      expect(ctx.logger.errors.single, startsWith('Lyrics failed'));
    });

    test('that got lost on the way are asked for again the next time', () async {
      final ctx = _Context(songs: 0)..addSong(newSong(1, extra: {'HasLyrics': true}));
      ctx.server.answers['GET /Audio/s1/Lyrics'] = const ServerUnreachable('');
      await ctx.sut.playAll(ctx.songs);
      await pumpEventQueue();
      expect(ctx.sut.song.value!.hasLyrics, isFalse, reason: 'nothing to show for now');

      ctx.server.answers['GET /Audio/s1/Lyrics'] = newWords('la');
      await ctx.sut.playAll(ctx.songs);
      await pumpEventQueue();

      expect(ctx.sut.lyrics.value!.verses.single.text, 'la');
      expect(ctx.sut.song.value!.hasLyrics, isTrue);
    });

    test('that turn out not to be there are not promised again', () async {
      final ctx = _Context(songs: 0)..addSong(newSong(1, extra: {'HasLyrics': true}));
      ctx.server.answers['GET /Audio/s1/Lyrics'] = 404;

      await ctx.sut.playAll(ctx.songs);
      await pumpEventQueue();
      await ctx.sut.togglePause();
      await ctx.sut.togglePause();
      await pumpEventQueue();

      expect(ctx.sut.song.value!.hasLyrics, isFalse);
      expect(ctx.server.to('/Audio/s1/Lyrics'), hasLength(1));
    });
  });
}
