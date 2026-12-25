import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'music_playback_test.dart' show MusicContext, newSong;

const _seconds = Duration(seconds: 1);

class _Context extends MusicContext {
  _Context({super.songs = 3}) {
    server.answers['GET /Items'] = () => {
      'Items': [for (final song in songs) song.json],
    };
  }

  late final sut = Entrance(player: player, music: music, library: library);

  Duration get place => player.playback.position.value;

  Future<void> press(ControlRequest request) async {
    await sut.press(request);
    await pumpEventQueue();
  }
}

void main() {
  test('plays what it is given from the title and the place asked for', () async {
    final ctx = _Context();

    final mayPlay = await ctx.sut.playTitles(['s1', 's2', 's3'], start: 1, from: _seconds * 40);

    expect(mayPlay, isTrue);
    expect(ctx.queued, ['s1', 's2', 's3']);
    expect((ctx.playing, ctx.place), ('s2', _seconds * 40));
  });

  test('goes on with an audiobook where someone left it', () async {
    final ctx = _Context(songs: 0)
      ..addSong(
        newSong(
          1,
          extra: {
            'Type': 'AudioBook',
            'UserData': {'PlaybackPositionTicks': (_seconds * 70).inTicks},
          },
        ),
      );

    await ctx.sut.playTitles(['s1']);

    expect(ctx.place, _seconds * 70);
  });

  test('begins with the file of a film that someone was in', () async {
    final ctx = _Context();
    final [film, part, _] = ctx.songs;

    await ctx.sut.play(() async => MediaPlay([film], from: _seconds * 40, parts: (files: [part], start: 0)));

    expect((ctx.queued.join(' '), ctx.playing, ctx.place), ('s1 s2', 's2', _seconds * 40));
  });

  for (final (what, ask) in <(String, Future<bool> Function(Entrance sut))>[
    ('playing', (sut) => sut.playTitles(['x1', 'x2'], start: 1)),
    ('playing an empty list', (sut) => sut.playTitles(const [])),
    ('adding', (sut) => sut.add(['x1'], isNext: false)),
  ]) {
    test('$what says so when there is nothing in it for this person, and leaves on what plays', () async {
      final ctx = _Context();
      await ctx.player.playAll(ctx.songs);
      ctx.server.answers['GET /Items'] = {'Items': <Object>[]};

      expect(await ask(ctx.sut), isFalse);
      expect((ctx.playing, ctx.player.isMoving), ('s1', true));
    });
  }

  test('mixes what someone wants mixed', () async {
    final ctx = _Context();

    await ctx.sut.play(() async => MediaPlay(ctx.songs, start: 1, isShuffled: true));

    expect((ctx.playing, ctx.queue.state.value.order), ('s2', PlaybackOrder.shuffle));
  });

  test('adds titles after this one and at the end', () async {
    final ctx = _Context();
    await ctx.player.playAll(ctx.songs);
    Future<void> add(int number, {required bool isNext}) async {
      ctx.server.answers['GET /Items'] = {
        'Items': [newSong(number)],
      };
      await ctx.sut.add(['s$number'], isNext: isNext);
    }

    await add(4, isNext: true);
    await add(5, isNext: false);

    expect(ctx.queued, ['s1', 's4', 's2', 's3', 's5']);
  });

  test('has a button for everything about what plays', () async {
    final ctx = _Context();
    await ctx.sut.playTitles(['s1', 's2', 's3']);

    await ctx.press(const ControlPress(ControlButton.pause));
    expect(ctx.player.isMoving, isFalse);
    await ctx.press(const ControlPress(ControlButton.play));
    expect(ctx.player.isMoving, isTrue);
    await ctx.press(const ControlPress(ControlButton.playPause));
    expect(ctx.player.isMoving, isFalse);

    await ctx.press(const ControlPress(ControlButton.next));
    expect(ctx.playing, 's2');
    await ctx.press(const ControlPress(ControlButton.previous));
    expect(ctx.playing, 's1');

    await ctx.press(const ControlSeek(Duration(seconds: 50)));
    await ctx.press(const ControlSkip(Duration(seconds: -20)));
    expect(ctx.place, _seconds * 30);

    await ctx.press(const ControlSpeed(1.5));
    await ctx.press(const ControlVolume(0.4));
    expect((ctx.player.playback.state.value.speed, ctx.player.playback.volume.value.level), (1.5, 40));

    await ctx.press(const ControlPress(ControlButton.stop));
    expect(ctx.player.isIdle, isTrue);
  });

  test('makes the song a favourite and mixes what follows, and undoes both', () async {
    final ctx = _Context();
    ctx.server.answers
      ..['POST /UserFavoriteItems/s1'] = {'IsFavorite': true}
      ..['DELETE /UserFavoriteItems/s1'] = {'IsFavorite': false};
    await ctx.sut.playTitles(['s1', 's2', 's3']);
    (bool, PlaybackOrder) look() {
      final QueueState(:current, :order) = ctx.queue.state.value;
      return (current!.item.isFavorite, order);
    }

    await ctx.press(const ControlPress(ControlButton.favorite));
    await ctx.press(const ControlPress(ControlButton.shuffle));
    expect(look(), (true, PlaybackOrder.shuffle));
    await ctx.press(const ControlPress(ControlButton.favorite));
    await ctx.press(const ControlPress(ControlButton.shuffle));

    expect(look(), (false, PlaybackOrder.defaultValue));
    expect(ctx.server.to('/UserFavoriteItems/s1'), hasLength(2));
  });

  test('repeats the queue, then the song, then nothing', () async {
    final ctx = _Context();
    await ctx.sut.playTitles(['s1', 's2']);
    RepeatMode look() => ctx.queue.state.value.repeat;

    await ctx.press(const ControlPress(ControlButton.repeat));
    expect(look(), RepeatMode.repeatAll);
    await ctx.press(const ControlPress(ControlButton.repeat));
    expect(look(), RepeatMode.repeatOne);
    await ctx.press(const ControlPress(ControlButton.repeat));

    expect(look(), RepeatMode.repeatNone);
  });

  test('goes to a title of the queue, and nowhere when it is gone from there', () async {
    final ctx = _Context();
    await ctx.sut.playTitles(['s1', 's2', 's3']);
    final last = ctx.queue.state.value.entries.last.id;

    await ctx.press(ControlEntry(last));
    expect(ctx.playing, 's3');
    await ctx.press(const ControlEntry('gone'));

    expect(ctx.playing, 's3');
  });

  test('changes nothing where nothing plays', () async {
    final ctx = _Context();

    for (final button in ControlButton.values) {
      await ctx.press(ControlPress(button));
    }
    await ctx.press(const ControlSeek(Duration(seconds: 50)));
    await ctx.press(const ControlVolume(0.4));

    expect(ctx.device.sessions, isEmpty);
    expect(ctx.place, Duration.zero);
    expect(ctx.player.playback.volume.value.level, PlaybackVolume.highest);
  });

  test('stopping also calls off what the server has not answered yet', () async {
    final ctx = _Context();
    final slow = Completer<Object?>();
    ctx.server.answers['GET /Items'] = slow;
    final playing = ctx.sut.playTitles(['s1']);

    await ctx.press(const ControlPress(ControlButton.stop));
    slow.complete({
      'Items': [newSong(1)],
    });

    // Something newer took its place, which is not the same as nothing being there.
    expect(await playing, isTrue);
    expect(ctx.player.isIdle, isTrue);
  });
}
