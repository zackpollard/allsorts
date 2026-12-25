import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_line.dart';
import 'fakes.dart';
import 'music_playback_test.dart' show MusicContext, newSong;
import 'playback_director_test.dart' show FakeDirector;

const _second = Duration(seconds: 1);
const _minute = Duration(minutes: 1);

class FakeControls implements MediaControls {
  final _requests = StreamController<ControlRequest>.broadcast(sync: true);

  /// All that was shown, in order.
  final log = <NowPlaying?>[];

  NowPlaying? get shown => log.lastOrNull;

  bool get isListenedTo => _requests.hasListener;

  void press(ControlRequest request) => _requests.add(request);

  @override
  Stream<ControlRequest> get requests => _requests.stream;

  @override
  bool showsQueue = false;

  @override
  bool showsOthers = false;

  @override
  Future<void> show(NowPlaying? playing) async => log.add(playing);
}

/// What an album or a film has, with a picture of its own.
Map<String, Object?> _picture(String tag) => {
  'ImageTags': {'Primary': tag},
};

Map<String, Object?> _episode(int number) => newSong(number, extra: const {'Type': 'Episode', 'MediaType': 'Video'});

const _everything = [
  'SetVolume', 'Mute', 'Unmute', 'SetShuffleQueue', 'SetRepeatMode', 'ChannelUp', 'ChannelDown', //
];

final _film = <String, Object?>{
  'Id': 's1',
  'Type': 'Movie',
  'Name': 'Low tide',
  'RunTimeTicks': (_minute * 40).inTicks,
};
final _song = {..._film, 'Type': 'Audio', 'MediaType': 'Audio'};

/// A TV that this person has chosen.
Map<String, Object?> _newDen({
  Map<String, Object?>? item,
  Map<String, Object?> play = const {},
  List<String> queue = const [],
  List<String> commands = _everything,
}) => {
  'Id': 'den',
  'DeviceName': 'Den',
  'SupportedCommands': commands,
  'NowPlayingItem': ?item,
  'NowPlayingQueue': [
    for (final id in queue) {'Id': id, 'PlaylistItemId': 'entry-$id'},
  ],
  if (queue.isNotEmpty) 'PlaylistItemId': 'entry-s1',
  'PlayState': {'PositionTicks': 0, 'CanSeek': true, 'IsPaused': false, 'VolumeLevel': 40, 'IsMuted': false, ...play},
};

String _nameCommand(Map<String, Object?> command) =>
    [command['Name'], ...?(command['Arguments'] as Map<String, Object?>?)?.values].join(' ');

class _Context extends MusicContext {
  _Context() : super(songs: 0);

  final controls = FakeControls();

  /// The pictures asked for, and their answers.
  final pictures = <String, Completer<Uint8List>>{};

  Duration steady() => now.difference(DateTime(2026));

  late final events = FakeLine().events(client);
  late final devices = RemoteDevices(
    client: client,
    events: events,
    player: player,
    library: library,
    music: Music(client: client, library: library, logger: logger, store: MemoryStore(), accountId: 'u1'),
    syncPlay: SyncPlay(
      client: client,
      events: events,
      player: player,
      library: library,
      profile: profile,
      settings: GroupSettings(MemoryStore()),
      steady: steady,
      logger: logger,
    ),
    userId: 'u1',
    steady: steady,
    logger: logger,
  );

  late final sut = ControlsLink(
    controls: controls,
    player: player,
    entrance: Entrance(player: player, music: music, library: library),
    devices: devices,
    profile: profile,
    findSpeeds: () => const [0.5, 1, 1.5, 2],
    loadPicture: (artwork) => (pictures[artwork.tag] = Completer()).future,
    now: () => now,
    logger: logger,
  )..start();

  NowPlaying get shown => controls.shown!;

  /// Plays everything that was added so far, from the first on.
  Future<void> play({Duration from = Duration.zero}) async {
    sut;
    await player.playAll(songs, from: from);
    await pumpEventQueue();
  }

  /// Lets it play on. The picture moves by [by], unless the player says something else.
  Future<void> pass(Duration time, {Duration? by}) async {
    now = now.add(time);
    device.current.position += by ?? time;
    await player.tick();
    await pumpEventQueue();
  }

  Future<void> press(ControlRequest request) async {
    controls.press(request);
    await pumpEventQueue();
  }
}

void main() {
  _Context given(List<Map<String, Object?>> items) {
    final ctx = _Context();
    items.forEach(ctx.addSong);
    return ctx;
  }

  Map<String, Object?> video(String type, Map<String, Object?> extra) =>
      newSong(1, extra: {'Type': type, 'MediaType': 'Video', ...extra});

  group('says what plays', () {
    for (final (what, item, name, detail, album) in [
      (
        'a song',
        newSong(
          1,
          extra: {
            'Artists': ['Ada', 'Zed'],
            'Album': 'Nights',
          },
        ),
        'Song 1',
        'Ada, Zed',
        'Nights',
      ),
      ('a song nobody knows anything about', newSong(1), 'Song 1', null, null),
      (
        'an audiobook',
        newSong(1, extra: {'Type': 'AudioBook', 'AlbumArtist': 'Ada', 'Album': 'The Book'}),
        'Song 1',
        'Ada',
        'The Book',
      ),
      (
        'an episode',
        video('Episode', {'Name': 'Pilot', 'SeriesName': 'Show', 'ParentIndexNumber': 1, 'IndexNumber': 2}),
        'Pilot',
        'Show · S1 E2',
        null,
      ),
      ('a film', video('Movie', {'Name': 'Film', 'Album': 'Never said'}), 'Film', null, null),
      ('a music video', video('MusicVideo', {'Name': 'Clip', 'AlbumArtist': 'Ada'}), 'Clip', 'Ada', null),
      (
        'a music video that only names who sings',
        video('MusicVideo', {
          'Name': 'Clip',
          'Artists': ['Zed'],
        }),
        'Clip',
        'Zed',
        null,
      ),
      (
        'a recording',
        video('Recording', {'Name': 'Show', 'EpisodeTitle': 'Pilot', 'ParentIndexNumber': 1, 'IndexNumber': 2}),
        'Show',
        'S1 E2 · Pilot',
        null,
      ),
    ]) {
      test('for $what', () async {
        final ctx = given([item]);

        await ctx.play();

        final PlayingTitle(:length, :isVideo) = ctx.shown.title;
        expect((ctx.shown.title.name, ctx.shown.title.detail, ctx.shown.title.album), (name, detail, album));
        expect((length, isVideo), (const Duration(minutes: 3), item['MediaType'] == 'Video'));
        expect(ctx.shown.status, PlayingStatus.playing);
      });
    }

    test('not to anyone when someone watches without a note', () async {
      final ctx = given([
        newSong(
          1,
          extra: {
            ..._picture('cover'),
            'Artists': ['Ada'],
            'Album': 'Nights',
          },
        ),
      ]);
      ctx.player.isUnnoted.value = true;

      await ctx.play();

      final PlayingTitle(:name, :detail, :album, :picture) = ctx.shown.title;
      expect((name, detail, album, picture), (null, null, null, null));
      expect(ctx.pictures, isEmpty);
      expect(ctx.shown.status, PlayingStatus.playing);
      ctx.player.isUnnoted.value = false;
      await pumpEventQueue();
      expect(ctx.shown.title.name, 'Song 1');
    });

    test('and that a channel has no length', () async {
      const sources = [
        {'Id': 't', 'IsInfiniteStream': true, 'SupportsTranscoding': true, 'TranscodingUrl': '/videos/t/master.m3u8'},
      ];
      final ctx = given([
        {'Id': 't', 'Name': 'One', 'Type': 'TvChannel', 'MediaType': 'Video', 'MediaSources': sources},
      ]);

      await ctx.play();

      expect((ctx.shown.title.name, ctx.shown.title.length), ('One', null));
      expect(ctx.shown.speeds, [1.0]);
      expect(ctx.shown.canSeek, isFalse);
      expect((ctx.shown.hasNext, ctx.shown.hasPrevious), (false, false));
    });

    test('and that a recording has none while it runs', () async {
      final ctx = given([
        video('Recording', {
          'MediaSources': [
            {
              'Id': 's1',
              'IsInfiniteStream': true,
              'RunTimeTicks': _minute.inTicks,
              'SupportsTranscoding': true,
              'TranscodingUrl': '/videos/s1/master.m3u8',
            },
          ],
        }),
      ]);

      await ctx.play();

      expect(ctx.shown.title.length, isNull);
    });
  });

  group('the picture', () {
    test('follows once it is there, and stays for the next song of the album', () async {
      final album = {'AlbumId': 'al1', 'AlbumPrimaryImageTag': 'cover'};
      final ctx = given([newSong(1, extra: album), newSong(2, extra: album)]);
      await ctx.play();
      expect(ctx.shown.title.picture, isNull);

      final bytes = Uint8List(1);
      ctx.pictures['cover']!.complete(bytes);
      await pumpEventQueue();
      expect(ctx.shown.title.picture, same(bytes));
      ctx.pictures.clear();
      await ctx.finishSong();

      expect(ctx.shown.title.name, 'Song 2');
      expect(ctx.shown.title.picture, same(bytes));
      expect(ctx.pictures, isEmpty);
    });

    test('is never that of the title before', () async {
      final ctx = given([newSong(1, extra: _picture('one')), newSong(2, extra: _picture('two')), newSong(3)]);
      await ctx.play();
      final late = ctx.pictures['one']!;
      await ctx.finishSong();

      late.complete(Uint8List(1));
      await pumpEventQueue();
      expect(ctx.shown.title.picture, isNull);
      ctx.pictures['two']!.complete(Uint8List(2));
      await pumpEventQueue();
      expect(ctx.shown.title.picture, hasLength(2));
      await ctx.finishSong();

      expect((ctx.shown.title.name, ctx.shown.title.picture), ('Song 3', null));
    });

    test('that cannot be had is done without', () async {
      final ctx = given([newSong(1, extra: _picture('one'))]);
      await ctx.play();

      ctx.pictures['one']!.completeError(const ServerUnreachable('address = media.home, port = 8096'));
      await pumpEventQueue();

      expect(ctx.shown.title.picture, isNull);
      expect(ctx.shown.status, PlayingStatus.playing);
      expect(ctx.logger.errors, isEmpty);
      expect(ctx.logger.notes.last, 'No picture for the media controls: ServerUnreachable');
    });
  });

  group('is told', () {
    test('nothing while it plays as the device expects', () async {
      final ctx = given([newSong(1)]);
      await ctx.play();
      ctx.controls.log.clear();

      for (var i = 0; i < 100; i++) {
        // Players are never quite exact.
        await ctx.pass(_second ~/ 2, by: Duration(milliseconds: i.isEven ? 300 : 700));
      }

      expect(ctx.controls.log, isEmpty);
    });

    test('nothing more often at another speed', () async {
      final ctx = given([video('Movie', const {})]);
      await ctx.play();
      await ctx.player.setSpeed(2);
      await pumpEventQueue();
      expect(ctx.shown.speed, 2);
      ctx.controls.log.clear();

      for (var i = 0; i < 20; i++) {
        await ctx.pass(_second, by: _second * 2);
      }

      expect(ctx.controls.log, isEmpty);
    });

    test('where it is when that is elsewhere', () async {
      final ctx = given([newSong(1)]);
      await ctx.play();
      await ctx.pass(_second * 10);

      await ctx.player.seekTo(_minute);
      await pumpEventQueue();

      expect((ctx.shown.position, ctx.shown.status), (_minute, PlayingStatus.playing));
      ctx.controls.log.clear();
      await ctx.pass(_second, by: Duration.zero);
      await ctx.pass(_second ~/ 2, by: _second ~/ 2);
      expect(ctx.shown.position, _minute + _second ~/ 2, reason: 'it had stood still for a moment');
      expect(ctx.controls.log.map((playing) => playing!.status), [PlayingStatus.waiting, PlayingStatus.playing]);
    });

    test('that it is paused, once, and by whomever', () async {
      final ctx = given([newSong(1)]);
      await ctx.play();
      await ctx.pass(_second * 10);

      ctx.device.current.emit(const PlayerInterrupted());
      await pumpEventQueue();
      expect((ctx.shown.status, ctx.shown.position), (PlayingStatus.paused, _second * 10));
      final told = ctx.controls.log.length;
      await ctx.pass(_minute, by: Duration.zero);
      expect(ctx.controls.log, hasLength(told));
      await ctx.player.unpause();
      await pumpEventQueue();

      expect((ctx.shown.status, ctx.shown.position), (PlayingStatus.playing, _second * 10));
    });

    test('that it goes on by itself after a call, unless somebody pauses it or the sound is gone for good', () async {
      final ctx = given([newSong(1)]);
      await ctx.play();
      expect(ctx.shown.awaitsSound, isFalse);

      for (final end in <Future<void> Function()>[
        () => ctx.press(const ControlPress(ControlButton.pause)),
        () async => ctx.device.current.emit(const PlayerInterrupted()),
      ]) {
        ctx.device.current.emit(const PlayerInterrupted(isBrief: true));
        await pumpEventQueue();
        expect((ctx.shown.status, ctx.shown.awaitsSound), (PlayingStatus.paused, true));

        await end();
        await pumpEventQueue();
        expect((ctx.shown.status, ctx.shown.awaitsSound), (PlayingStatus.paused, false));
        await ctx.press(const ControlPress(ControlButton.play));
        expect((ctx.shown.status, ctx.shown.awaitsSound), (PlayingStatus.playing, false));
      }
    });

    test('that it still loads, and what', () async {
      final ctx = given([newSong(1)]);
      ctx.device.holdPrepare = Completer();

      unawaited(ctx.play(from: _minute));
      await pumpEventQueue();
      expect((ctx.shown.title.name, ctx.shown.status), ('Song 1', PlayingStatus.waiting));
      ctx.device.holdPrepare!.complete();
      await pumpEventQueue();

      expect((ctx.shown.status, ctx.shown.position), (PlayingStatus.playing, _minute));
    });

    test('that someone paused it while it still loads, and that they changed their mind', () async {
      final ctx = given([newSong(1)]);
      ctx.device.holdPrepare = Completer();
      unawaited(ctx.play());
      await pumpEventQueue();

      await ctx.player.pause();
      await pumpEventQueue();
      expect(ctx.shown.status, PlayingStatus.paused);
      await ctx.player.unpause();
      await pumpEventQueue();

      expect(ctx.shown.status, PlayingStatus.waiting);
      ctx.device.holdPrepare!.complete();
    });

    test('once that something else plays, in as few words as that takes', () async {
      final ctx = given([newSong(1), newSong(2)]);
      await ctx.play();
      await ctx.pass(_minute);
      ctx.controls.log.clear();

      await ctx.press(const ControlPress(ControlButton.next));

      expect(ctx.controls.log.map((playing) => (playing!.title.name, playing.status, playing.position)), [
        ('Song 2', PlayingStatus.waiting, Duration.zero),
        ('Song 2', PlayingStatus.waiting, Duration.zero),
        ('Song 2', PlayingStatus.playing, Duration.zero),
      ], reason: 'the second is when the length is known');
    });

    test('the same words as the same object', () async {
      final ctx = given([newSong(1)]);
      await ctx.play();
      final title = ctx.shown.title;

      await ctx.player.pause();
      await pumpEventQueue();

      expect(ctx.shown.title, same(title));
    });

    test('that the same song is another one the second time', () async {
      final ctx = given([newSong(1)]);
      ctx.sut;
      await ctx.player.playAll([ctx.songs.single, ctx.songs.single]);
      await pumpEventQueue();
      final first = ctx.shown.title.id;

      await ctx.finishSong();

      expect(ctx.shown.title.id, isNot(first));
    });

    test('that something failed as a pause, from which it can be tried again', () async {
      final ctx = given([newSong(1)]);
      ctx.server.answers['GET /Items/s1'] = const ServerUnreachable('');
      await ctx.play();
      expect((ctx.shown.status, ctx.shown.canSeek), (PlayingStatus.paused, false));

      ctx.server.answers['GET /Items/s1'] = newSong(1);
      await ctx.press(const ControlPress(ControlButton.playPause));

      expect(ctx.shown.status, PlayingStatus.playing);
    });

    test('that a song goes on by itself once the server is back, until nobody waits for that any more', () async {
      final ctx = given([newSong(1)]);
      ctx.server.answers['GET /Items/s1'] = const ServerUnreachable('');
      await ctx.play();
      expect((ctx.shown.status, ctx.shown.awaitsServer), (PlayingStatus.paused, true));

      await ctx.press(const ControlPress(ControlButton.pause));
      expect(ctx.shown.awaitsServer, isFalse, reason: 'it would be back paused');
      await ctx.press(const ControlPress(ControlButton.play));
      expect(ctx.shown.awaitsServer, isTrue);
      ctx.now = ctx.now.add(outageLimit + _second);
      await ctx.player.tick();
      await pumpEventQueue();

      expect((ctx.shown.status, ctx.shown.awaitsServer), (PlayingStatus.paused, false));
    });

    test('how loud it is, and that it is silent', () async {
      final ctx = given([newSong(1)]);
      ctx.player.setLevel(40);
      await ctx.play();
      expect(ctx.shown.volume, 0.4);

      ctx.player.toggleMute();
      await pumpEventQueue();

      expect(ctx.shown.volume, 0);
    });

    test('nothing more once it is over', () async {
      final ctx = given([newSong(1)]);
      await ctx.play();

      await ctx.finishSong();

      expect(ctx.controls.shown, isNull);
      expect(ctx.controls.log.where((playing) => playing == null), hasLength(1));
    });
  });

  group('between two episodes', () {
    Future<_Context> finishFirst() async {
      final ctx = given([_episode(1), _episode(2)]);
      ctx.person.isNextOffered.value = false;
      await ctx.play();
      await ctx.finishSong();
      expect(ctx.player.state.value.phase, QueuePhase.upNext);
      return ctx;
    }

    test('it waits for the next, and pause keeps it from coming', () async {
      final ctx = await finishFirst();
      expect((ctx.shown.status, ctx.shown.canSeek), (PlayingStatus.waiting, false));

      await ctx.press(const ControlPress(ControlButton.pause));
      expect(ctx.shown.status, PlayingStatus.paused);
      await ctx.press(const ControlPress(ControlButton.play));

      expect((ctx.shown.title.name, ctx.shown.status), ('Song 2', PlayingStatus.playing));
    });
  });

  group('offers', () {
    test('the next and the one before where there is one', () async {
      final ctx = given([
        for (final number in [1, 2]) video('Movie', {'Id': 's$number', 'Name': 'Song $number'}),
      ]);
      ctx.sut;
      await ctx.play();
      expect((ctx.shown.hasPrevious, ctx.shown.hasNext), (false, true));

      await ctx.player.next();
      await pumpEventQueue();

      expect((ctx.shown.hasPrevious, ctx.shown.hasNext), (true, false));
    });

    test('to begin a song again', () async {
      final ctx = given([newSong(1)]);

      await ctx.play();

      expect(ctx.shown.hasPrevious, isTrue);
    });

    test('a heart and mixing for songs alone, and says how both are', () async {
      final ctx = given([newSong(1), newSong(2)]);
      ctx.server.answers['POST /UserFavoriteItems/s1'] = {'IsFavorite': true};
      await ctx.play();
      expect((ctx.shown.isFavorite, ctx.shown.isShuffled), (false, false));

      await ctx.press(const ControlPress(ControlButton.favorite));
      await ctx.press(const ControlPress(ControlButton.shuffle));

      expect((ctx.shown.isFavorite, ctx.shown.isShuffled), (true, true));
      for (final type in ['Movie', 'AudioBook']) {
        final ctx = given([
          newSong(1, extra: {'Type': type, 'MediaType': type == 'Movie' ? 'Video' : 'Audio'}),
        ]);
        await ctx.play();
        expect((ctx.shown.isFavorite, ctx.shown.isShuffled), (null, null), reason: type);

        await ctx.press(const ControlPress(ControlButton.favorite));
        await ctx.press(const ControlPress(ControlButton.shuffle));
        expect(ctx.server.to('/UserFavoriteItems/s1'), isEmpty);
        expect(ctx.queue.state.value.order, PlaybackOrder.defaultValue);
      }
    });

    test('to repeat songs, and says how', () async {
      final ctx = given([newSong(1), newSong(2)]);
      await ctx.play();
      expect(ctx.shown.repeat, RepeatMode.repeatNone);

      await ctx.press(const ControlPress(ControlButton.repeat));

      expect(ctx.shown.repeat, RepeatMode.repeatAll);
    });

    test('nobody to repeat a film', () async {
      final ctx = given([video('Movie', const {})]);
      await ctx.play();

      await ctx.press(const ControlPress(ControlButton.repeat));

      expect(ctx.shown.repeat, isNull);
      expect(ctx.queue.state.value.repeat, RepeatMode.repeatNone);
    });

    test('another speed for videos and audiobooks, but not for songs', () async {
      for (final (type, isOffered) in [('Movie', true), ('AudioBook', true), ('Audio', false)]) {
        final ctx = given([
          newSong(1, extra: {'Type': type, 'MediaType': type == 'Movie' ? 'Video' : 'Audio'}),
        ]);

        await ctx.play();

        expect(ctx.shown.speeds.length > 1, isOffered, reason: type);
      }
    });

    test('no other speed for as long as someone is in a group', () async {
      final ctx = given([video('Movie', const {})]);
      await ctx.play();

      await ctx.player.pause();
      await pumpEventQueue();
      expect(ctx.shown.speeds, hasLength(4));

      ctx.player.director = FakeDirector();
      await pumpEventQueue();
      expect(ctx.shown.speeds, [1.0]);
      ctx.player.director = null;
      await pumpEventQueue();

      expect(ctx.shown.speeds, hasLength(4));
    });
  });

  group('the queue', () {
    const album = {
      'AlbumId': 'al1',
      'AlbumPrimaryImageTag': 'cover',
      'Artists': ['Ada'],
    };

    test('is there where the device shows it, and any title in it can be chosen', () async {
      final ctx = given([newSong(1, extra: album), newSong(2, extra: album), newSong(3)])..controls.showsQueue = true;
      await ctx.play();

      final [first, second, third] = ctx.shown.queue;
      expect(first.id, ctx.shown.title.id);
      expect((second.name, second.detail, second.length), ('Song 2', 'Ada', const Duration(minutes: 3)));
      expect((second.picture!.itemId, second.picture!.tag), ('al1', 'cover'));
      expect((third.detail, third.picture), (null, null));
      await ctx.press(ControlEntry(third.id));

      expect((ctx.playing, ctx.shown.title.id), ('s3', third.id));
    });

    test('is the same list from song to song, and another one for other titles', () async {
      final ctx = given([newSong(1), newSong(2)])..controls.showsQueue = true;
      await ctx.play();
      final queue = ctx.shown.queue;

      await ctx.press(const ControlPress(ControlButton.next));
      expect(ctx.shown.queue, same(queue));
      ctx.queue.addNext(ctx.songs);
      await pumpEventQueue();

      expect(ctx.shown.queue, hasLength(4));
    });

    for (final (what, item, isUnnoted, showsQueue) in [
      ('where the device has no place for it', newSong(1), false, false),
      ('of videos', video('Movie', const {}), false, true),
      ('when someone listens without a note', newSong(1), true, true),
    ]) {
      test('is not there $what', () async {
        final ctx = given([item])..controls.showsQueue = showsQueue;
        ctx.player.isUnnoted.value = isUnnoted;

        await ctx.play();

        expect(ctx.shown.queue, isEmpty);
      });
    }
  });

  group('what is pressed', () {
    test('goes to the player', () async {
      final ctx = given([
        video('Movie', const {}),
        video('Movie', const {'Id': 's2'}),
      ]);
      await ctx.play();
      await ctx.pass(_minute);
      PlaybackPhase phase() => ctx.player.playback.state.value.phase;

      await ctx.press(const ControlPress(ControlButton.pause));
      expect(phase(), PlaybackPhase.paused);
      await ctx.press(const ControlPress(ControlButton.play));
      expect(phase(), PlaybackPhase.playing);
      await ctx.press(const ControlPress(ControlButton.playPause));
      expect(phase(), PlaybackPhase.paused);
      await ctx.press(ControlSkip(-_second * 10));
      expect(ctx.player.playback.position.value, _second * 50);
      await ctx.press(ControlSkip(_second * 20));
      expect(ctx.player.playback.position.value, _second * 70);
      await ctx.press(const ControlSeek(_minute));
      expect(ctx.player.playback.position.value, _minute);
      await ctx.press(const ControlPress(ControlButton.next));
      expect(ctx.playing, 's2');
      await ctx.press(const ControlPress(ControlButton.previous));
      expect(ctx.playing, 's1');
      await ctx.press(const ControlPress(ControlButton.stop));
      expect(ctx.player.isIdle, isTrue);
    });

    for (final (asked, played) in [(1.5, 1.5), (1.4, 1.5), (9.0, 2.0), (0.1, 0.5)]) {
      test('as speed $asked is $played, which it can do', () async {
        final ctx = given([video('Movie', const {})]);
        await ctx.play();

        await ctx.press(ControlSpeed(asked));

        expect((ctx.player.playback.state.value.speed, ctx.shown.speed), (played, played));
      });
    }

    for (final (asked, level) in [(0.25, 25), (0.0, 0), (1.5, 100), (-1.0, 0)]) {
      test('as volume $asked makes it play at $level', () async {
        final ctx = given([newSong(1)]);
        await ctx.play();

        await ctx.press(ControlVolume(asked));

        expect(ctx.player.playback.volume.value.level, level);
        expect(ctx.shown.volume, level / 100);
      });
    }

    test('although it was not offered is left', () async {
      final ctx = given([newSong(1)]);
      ctx.server.answers['GET /Items/s1'] = const ServerUnreachable('');
      await ctx.play();

      await ctx.press(const ControlSpeed(2));
      await ctx.press(ControlSkip(_minute));
      await ctx.press(const ControlSeek(_minute));

      expect(ctx.player.playback.state.value.speed, 1);
      expect(ctx.player.playback.position.value, Duration.zero);
    });

    test('is left where it would only cost someone their place in a film', () async {
      final ctx = given([video('Movie', const {})]);
      await ctx.play();
      await ctx.pass(_minute);

      await ctx.press(const ControlPress(ControlButton.previous));

      expect(ctx.player.playback.position.value, _minute);
    });

    test('goes to the group while there is one', () async {
      final ctx = given([video('Movie', const {})]);
      await ctx.play();
      final director = ctx.player.director = FakeDirector();

      await ctx.press(const ControlPress(ControlButton.pause));
      await ctx.press(const ControlSeek(_minute));

      expect(director.log, ['pause', 'seek 60']);
    });

    test('shows that someone is there', () async {
      final ctx = given([_episode(1), _episode(2)]);
      ctx.person
        ..isNextOffered.value = false
        ..stillWatching.value = StillWatchingLimit.short;
      await ctx.play();
      ctx.now = ctx.now.add(StillWatchingLimit.short.duration);

      await ctx.press(const ControlSpeed(1));
      await ctx.finishSong();

      expect(ctx.player.state.value.isAskingToGoOn, isFalse);
      expect(ctx.player.state.value.phase, QueuePhase.upNext);
    });

    test('does nothing when nothing plays', () async {
      final ctx = given([newSong(1)])..sut;

      await ctx.press(const ControlPress(ControlButton.play));

      expect(ctx.controls.log, isEmpty);
      expect(ctx.device.sessions, isEmpty);
    });
  });

  group('what plays on another device', () {
    /// Somebody who has chosen the TV in the den, and controls that show it.
    Future<_Context> choose({List<String> commands = _everything, bool showsOthers = true}) async {
      final ctx = _Context()
        ..controls.showsOthers = showsOthers
        ..sut;
      ctx.server.answers.addAll({
        for (final button in ['Pause', 'Unpause', 'Stop', 'Seek', 'NextTrack', 'PreviousTrack'])
          'POST /Sessions/den/Playing/$button': 204,
        'POST /Sessions/den/Command': 204,
      });
      await ctx.devices.choose(SessionInfoDto(_newDen(commands: commands)));
      await pumpEventQueue();
      return ctx;
    }

    Future<void> tell(_Context ctx, Map<String, Object?> session) async {
      ctx.devices.current.value!.receive(SessionInfoDto(session));
      await pumpEventQueue();
    }

    /// What it was told, without what somebody just looked up.
    List<String> toldTo(_Context ctx) => [
      for (final request in ctx.server.requests)
        if (request.uri.path case final path when path.startsWith('/Sessions/den/'))
          path.endsWith('/Command')
              ? _nameCommand(request.body! as Map<String, Object?>)
              : [path.split('/').last, ?request.uri.queryParameters['seekPositionTicks']].join(' '),
    ];

    test('is shown with its device, its place and how loud it is', () async {
      final ctx = await choose();
      expect(ctx.controls.shown, isNull);

      await tell(ctx, _newDen(item: _film, play: {'PositionTicks': _minute.inTicks}));

      expect((ctx.shown.title.name, ctx.shown.title.detail), ('Low tide', 'Den'));
      expect((ctx.shown.title.isVideo, ctx.shown.title.length), (true, _minute * 40));
      expect((ctx.shown.status, ctx.shown.position), (PlayingStatus.playing, _minute));
      expect((ctx.shown.isElsewhere, ctx.shown.loudness), (true, (level: 40, isMuted: false)));
      expect((ctx.shown.canSeek, ctx.shown.isFavorite), (true, null));
      expect(ctx.shown.speeds, [1]);
    });

    test('is told once, and again when it is paused, waits, is louder or over', () async {
      final ctx = await choose();
      await tell(ctx, _newDen(item: _film));
      ctx.now = ctx.now.add(_minute);
      await tell(ctx, _newDen(item: _film, play: {'PositionTicks': _minute.inTicks}));
      expect(ctx.controls.log, hasLength(1));

      await tell(ctx, _newDen(item: _film, play: {'PositionTicks': _minute.inTicks, 'IsPaused': true}));
      expect(ctx.shown.status, PlayingStatus.paused);
      ctx.devices.current.value!.receive(SessionInfoDto(_newDen(item: _film)), isHeld: true);
      await pumpEventQueue();
      expect(ctx.shown.status, PlayingStatus.waiting);
      await tell(ctx, _newDen(item: _film, play: {'VolumeLevel': 0, 'IsMuted': true}));
      expect(ctx.shown.loudness, (level: 0, isMuted: true));

      ctx.devices.release();
      await pumpEventQueue();
      expect(ctx.controls.shown, isNull);
    });

    test('is not shown where that is not for others', () async {
      final ctx = await choose(showsOthers: false);

      await tell(ctx, _newDen(item: _film));

      expect(ctx.controls.log, isEmpty);
    });

    test('does what is pressed', () async {
      final ctx = await choose();
      await tell(ctx, _newDen(item: _song, play: {'PositionTicks': _minute.inTicks}));

      for (final request in [
        const ControlPress(ControlButton.pause),
        const ControlPress(ControlButton.playPause),
        const ControlPress(ControlButton.play),
        const ControlPress(ControlButton.next),
        const ControlPress(ControlButton.previous),
        const ControlPress(ControlButton.shuffle),
        const ControlPress(ControlButton.shuffle),
        const ControlPress(ControlButton.repeat),
        const ControlSkip(Duration(seconds: 30)),
        const ControlSeek(Duration(seconds: 20)),
        const ControlVolume(0.25),
        const ControlVolumeStep(isLouder: true),
        const ControlVolumeStep(isLouder: false),
        const ControlMute(isMuted: false),
        const ControlMute(isMuted: true),
        const ControlMute(isMuted: false),
        const ControlPress(ControlButton.stop),
      ]) {
        await ctx.press(request);
      }

      expect(toldTo(ctx), [
        'Pause', 'Unpause', 'Unpause', 'NextTrack', 'PreviousTrack', //
        'SetShuffleQueue Shuffle', 'SetShuffleQueue Sorted', 'SetRepeatMode RepeatAll',
        'Seek ${(_minute + _second * 30).inTicks}', 'Seek ${(_second * 20).inTicks}',
        'SetVolume 25', 'SetVolume 30', 'SetVolume 25', 'Mute', 'Unmute', 'Stop',
      ]);
      expect(ctx.controls.shown, isNull);
    });

    test('is not asked for what it does not know', () async {
      final ctx = await choose(commands: const []);
      await tell(ctx, _newDen(item: _song, commands: const [], play: {'CanSeek': false}));
      expect((ctx.shown.loudness, ctx.shown.isShuffled, ctx.shown.repeat), (null, null, null));

      for (final request in [
        const ControlVolume(0.5),
        const ControlVolumeStep(isLouder: true),
        const ControlMute(isMuted: true),
        const ControlSeek(_minute),
        const ControlSpeed(2),
        const ControlPress(ControlButton.favorite),
        const ControlPress(ControlButton.shuffle),
        const ControlPress(ControlButton.repeat),
      ]) {
        await ctx.press(request);
      }

      expect(toldTo(ctx), isEmpty);
    });

    for (final (what, item, queue, (:before, :after)) in [
      ('a film alone', _film, const ['s1'], (before: false, after: false)),
      ('the first of two', _film, const ['s1', 's2'], (before: false, after: true)),
      ('the last of two', _film, const ['s0', 's1'], (before: true, after: false)),
      ('a song alone', _song, const ['s1'], (before: true, after: false)),
      ('a film of which no queue is known', _film, const <String>[], (before: false, after: false)),
      (
        'an episode of which no queue is known',
        {..._film, 'Type': 'Episode'},
        const <String>[],
        (before: true, after: true),
      ),
      (
        'a channel',
        const {'Id': 's1', 'Type': 'TvChannel', 'Name': 'One'},
        const <String>[],
        (before: true, after: true),
      ),
    ]) {
      test('of $what offers ${[if (before) 'the one before', if (after) 'the next'].join(' and ')}', () async {
        final ctx = await choose();

        await tell(ctx, _newDen(item: item, queue: queue));

        expect((ctx.shown.hasPrevious, ctx.shown.hasNext), (before, after));
      });
    }

    test('is a secret from the lock screen when someone watches without a note', () async {
      final ctx = await choose();
      ctx.player.isUnnoted.value = true;

      await tell(ctx, _newDen(item: _film));

      expect((ctx.shown.title.name, ctx.shown.title.detail), (null, 'Den'));
    });
  });

  group('once stopped', () {
    test('it leaves nothing behind and does nothing any more', () async {
      final ctx = given([newSong(1, extra: _picture('one'))]);
      await ctx.play();
      ctx.player.queue.setRepeat(RepeatMode.repeatAll);

      ctx.sut.stop();
      expect(ctx.controls.shown, isNull);
      final told = ctx.controls.log.length;
      ctx.pictures['one']!.complete(Uint8List(1));
      await ctx.press(const ControlPress(ControlButton.pause));
      await ctx.player.seekTo(_minute);
      await pumpEventQueue();

      expect(ctx.controls.log, hasLength(told));
      expect(ctx.controls.isListenedTo, isFalse);
      expect(ctx.player.isMoving, isTrue);
    });

    test('and started again it shows what plays by then, once', () async {
      final ctx = given([newSong(1, extra: _picture('one'))]);
      await ctx.play();
      ctx.sut.stop();
      await ctx.pass(_minute);

      ctx.sut
        ..start()
        ..start();

      expect(ctx.shown.position, _minute);
      final told = ctx.controls.log.length;
      await ctx.press(const ControlPress(ControlButton.pause));
      expect(ctx.controls.log, hasLength(told + 1));
      ctx.sut.stop();
      expect(ctx.controls.isListenedTo, isFalse);
    });
  });
}
