import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'playback_test.dart' show FakePlayer;
import 'queue_player_test.dart' show TestContext, newItem;

const _picture = {'Type': 'Video', 'Index': 0, 'Codec': 'h264', 'BitRate': 8000000};
const _minute = Duration(minutes: 1);

Map<String, Object?> _sound(int index, {int? channels = 2, bool isDefault = false, bool isExternal = false}) => {
  'Type': 'Audio',
  'Index': index,
  'Codec': 'aac',
  'Channels': channels,
  'IsDefault': isDefault,
  'IsExternal': isExternal,
};

/// A file on the server, with a picture and these [sounds].
Map<String, Object?> _newTitle(
  String id, {
  String type = 'Episode',
  List<Map<String, Object?>>? sounds,
  int heard = 1,
  bool isGrowing = false,
}) => {
  ...newItem(id, type: type),
  'MediaType': 'Video',
  'MediaSources': [
    {
      'Id': id,
      'Container': 'mkv',
      'Protocol': 'File',
      'RunTimeTicks': isGrowing ? null : const Duration(minutes: 20).inTicks,
      'IsInfiniteStream': isGrowing,
      'DefaultAudioStreamIndex': heard,
      'DefaultSubtitleStreamIndex': 9,
      'SupportsDirectPlay': true,
      'TranscodingUrl': '/videos/$id/master.m3u8?VideoBitrate=292000&AudioBitrate=128000&PlaySessionId=$id',
      'MediaStreams': [
        _picture,
        ...sounds ?? [_sound(1)],
        {'Type': 'Subtitle', 'Index': 9, 'Codec': 'subrip', 'IsTextSubtitleStream': true},
      ],
    },
  ],
};

TestContext _newContext([Map<String, Object?>? first]) {
  final ctx = TestContext();
  for (final title in [first ?? _newTitle('e1'), _newTitle('e2'), _newTitle('e3')]) {
    final id = title['Id']! as String;
    ctx.server.answers['GET /Items/$id'] = title;
    ctx.server.answers['POST /Items/$id/PlaybackInfo'] = {'PlaySessionId': id, 'MediaSources': title['MediaSources']};
  }
  ctx.server.answers['DELETE /Videos/ActiveEncodings'] = 204;
  return ctx;
}

extension on TestContext {
  /// Has the sound of a title played, with the others after it.
  Future<void> listen({Duration? from, List<String> ids = const ['e1', 'e2']}) async {
    await sut.playAll([
      for (final id in ids) BaseItemDto(server.answers['GET /Items/$id']! as Map<String, Object?>).asSound,
    ], from: from);
    await pumpEventQueue();
  }

  Uri get opened => player.current.uri;

  /// Plays for so long, as the player tells it.
  Future<void> goOn(Duration length) {
    player.current.position += length;
    return wait(length);
  }

  Map<String, String> get asked => opened.queryParameters;

  Future<void> allow({bool canConvertSound = true, bool canConvertPicture = true, bool isAutoplayOn = true}) async {
    server.answers['GET /Users/Me'] = {
      'Id': 'u',
      'Configuration': {'EnableNextEpisodeAutoPlay': isAutoplayOn},
      'Policy': {
        'EnableMediaPlayback': true,
        'EnableAudioPlaybackTranscoding': canConvertSound,
        'EnableVideoPlaybackTranscoding': canConvertPicture,
      },
    };
    await profile.load();
  }
}

void main() {
  test('a title as sound is taken for something to listen to, and stays what it is', () {
    final film = BaseItemDto(_newTitle('f', type: 'Movie'));

    expect((film.isHeard, film.isSoundAlone), (false, false));
    expect((film.asSound.isHeard, film.asSound.isSoundAlone, film.asSound.type), (true, true, BaseItemKind.movie));
    expect(film.asSound.asSound, film.asSound);
    final song = BaseItemDto.of(id: 's', type: BaseItemKind.audio, mediaType: MediaType.audio);
    expect((song.isHeard, song.isSoundAlone), (true, false));
  });

  test('a radio channel is no title without its picture', () {
    final channel = BaseItemDto(const {'Id': 'r', 'Type': 'TvChannel', 'ChannelType': 'Radio', 'MediaType': 'Audio'});

    expect((channel.isHeard, channel.isSoundAlone), (true, false));
  });

  for (final (item, line) in const [
    ({'Type': 'Episode', 'SeriesName': 'Show', 'ParentIndexNumber': 1, 'IndexNumber': 2}, 'Show · S1 E2'),
    ({'Type': 'Episode'}, ''),
    ({'Type': 'Recording', 'EpisodeTitle': 'Pilot'}, 'Pilot'),
    ({'Type': 'MusicVideo', 'AlbumArtist': 'Her'}, 'Her'),
    ({'Type': 'Movie', 'Album': 'Never said'}, ''),
  ]) {
    test('below the name of ${item['Type']} stands "$line", with and without its picture', () {
      final title = BaseItemDto({...item, 'MediaType': 'Video'});

      expect((title.playedLine, title.asSound.playedLine), (line, line));
    });
  }

  group('the sound of a file', () {
    test('comes by itself from the place on, without a word about the picture', () async {
      final ctx = _newContext();

      await ctx.listen(from: _minute * 5);

      expect(ctx.opened.path, '/Audio/e1/stream.aac');
      expect(ctx.asked, containsPair('startTimeTicks', '${(_minute * 5).inTicks}'));
      expect(ctx.asked, containsPair('mediaSourceId', 'e1'));
      expect(ctx.asked, containsPair('audioBitRate', '$soundAloneBitrate'));
      expect((ctx.player.picture, ctx.player.isGrowing), (null, true));
      expect(ctx.server.to('/Items/e1/PlaybackInfo'), isEmpty);
      expect((ctx.sut.hasVideo, ctx.sut.playback.state.value.phase), (false, PlaybackPhase.playing));
    });

    test('is asked for no better than the music on this line', () async {
      final ctx = _newContext();
      ctx.device.musicQuality.value = const Quality.upTo(96000);

      await ctx.listen();

      expect(ctx.asked, containsPair('audioBitRate', '96000'));
    });

    test('tells the server the place in the title, and that it is over', () async {
      final ctx = _newContext();
      await ctx.listen(from: _minute * 5, ids: ['e1']);
      ctx.player.current.position = _minute * 2;
      await ctx.wait(const Duration(minutes: 2));

      final said = ctx.server.to('/Sessions/Playing/Progress').last.body! as Map<String, Object?>;
      expect((said['ItemId'], said['PositionTicks']), ('e1', (_minute * 7).inTicks));

      ctx.player.current.position = _minute * 15;
      await ctx.wait(_minute * 13);
      ctx.player.current.emit(const PlayerEnded());
      await pumpEventQueue();
      final end = ctx.server.to('/Sessions/Playing/Stopped').last.body! as Map<String, Object?>;
      expect((end['ItemId'], end['PositionTicks']), ('e1', (_minute * 20).inTicks));
    });

    test('is asked for anew with each jump, by another name', () async {
      final ctx = _newContext();
      await ctx.listen();
      await ctx.playUpTo(_minute);
      final first = ctx.player.current;

      await ctx.sut.seekBy(const Duration(seconds: 30));
      await pumpEventQueue();

      expect(first.isClosed, isTrue);
      expect(ctx.asked, containsPair('startTimeTicks', '${const Duration(seconds: 90).inTicks}'));
      expect(ctx.asked['playSessionId'], isNot(first.uri.queryParameters['playSessionId']));
      expect(ctx.player.current.log, ['prepare', 'play']);
      await ctx.playUpTo(const Duration(seconds: 3));
      expect(ctx.sut.playback.position.value, const Duration(seconds: 93));
    });

    test('goes on at its place with speed and loudness after a jump, and stays paused', () async {
      final ctx = _newContext();
      await ctx.listen();
      await ctx.sut.setSpeed(1.5);
      await ctx.sut.playback.setVolume(const PlaybackVolume(level: 50));
      await ctx.sut.pause();

      await ctx.sut.seekTo(_minute * 3);
      await pumpEventQueue();

      expect(ctx.player.current.log, ['prepare', 'volume 0.50', 'speed 1.5']);
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);
    });

    test('is opened again at its place when the line broke', () async {
      final ctx = _newContext();
      await ctx.listen();
      ctx.player.current.position = _minute * 4;
      await ctx.wait(_minute * 4);

      ctx.player.current.emit(const PlayerFailed('connection reset'));
      await pumpEventQueue();

      expect(ctx.opened.path, '/Audio/e1/stream.aac');
      expect(ctx.asked, containsPair('startTimeTicks', '${(_minute * 4).inTicks}'));
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('goes on from there when a jump does not get through', () async {
      final ctx = _newContext();
      await ctx.listen();
      ctx.player.current.position = _minute;
      await ctx.wait(_minute);
      ctx.player.failures.add('no line');

      await ctx.sut.seekTo(_minute * 9);
      await pumpEventQueue();

      expect(ctx.asked, containsPair('startTimeTicks', '${(_minute * 9).inTicks}'));
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('closed while it opens leaves nothing open', () async {
      final ctx = _newContext();
      ctx.player.holdPrepare = Completer();
      unawaited(ctx.listen());
      await pumpEventQueue();

      final stopped = ctx.sut.stop();
      ctx.player.holdPrepare!.completeError(const PlayerException('Closed'));
      await stopped;
      await pumpEventQueue();

      expect(ctx.player.sessions.map((session) => session.isClosed), [true]);
      expect(ctx.sut.isIdle, isTrue);
    });
  });

  group('where the server cannot send the sound by itself', () {
    for (final (name, sounds, heard, isAlone) in [
      ('the usual track of several', [_sound(1), _sound(2, isDefault: true)], 2, true),
      ('another than the usual one', [_sound(1, isDefault: true), _sound(2)], 2, false),
      ('the one with the most channels', [_sound(1), _sound(2, channels: 6)], 2, true),
      ('the first of equal ones', [_sound(1), _sound(2)], 1, true),
      ('not the first of equal ones', [_sound(1), _sound(2)], 2, false),
      ('one of several without known channels', [_sound(1, channels: null), _sound(2)], 1, false),
      ('the only one without known channels', [_sound(1, channels: null)], 1, true),
      ('one with a file beside it', [_sound(1), _sound(2, isExternal: true)], 1, false),
    ]) {
      test('$name comes ${isAlone ? 'alone' : 'with the smallest picture'}', () async {
        final ctx = _newContext(_newTitle('e1', sounds: sounds, heard: heard));

        await ctx.listen();

        expect(ctx.opened.path, isAlone ? '/Audio/e1/stream.aac' : '/videos/e1/master.m3u8');
      });
    }

    test('it is asked for with a picture as small as a stamp, and without subtitles in it', () async {
      final ctx = _newContext(_newTitle('e1', sounds: [_sound(1, isDefault: true), _sound(2)], heard: 2));

      await ctx.listen(from: _minute);

      final body = ctx.server.to('/Items/e1/PlaybackInfo').single.body! as Map<String, Object?>;
      expect((body['AudioStreamIndex'], body['SubtitleStreamIndex']), (2, noSubtitles));
      expect((body['EnableDirectPlay'], body['AllowVideoStreamCopy']), (false, false));
      expect(ctx.asked, containsPair('VideoBitrate', '$unseenPictureBitrate'));
      expect(ctx.asked, containsPair('MaxWidth', '$unseenPictureWidth'));
      expect(ctx.player.picture, isNull);
      expect(ctx.player.current.log, ['prepare', 'seek 60', 'play']);
      expect(ctx.server.requests.where((request) => request.uri.path.contains('Subtitles')), isEmpty);
    });

    test('someone for whom no sound is converted gets the small picture with it', () async {
      final ctx = _newContext();
      await ctx.allow(canConvertSound: false);

      await ctx.listen();

      expect(ctx.opened.path, '/videos/e1/master.m3u8');
    });

    test('someone for whom nothing is converted gets the file, and does not see its picture', () async {
      final ctx = _newContext();
      await ctx.allow(canConvertSound: false, canConvertPicture: false);

      await ctx.listen();

      expect((ctx.opened.path, ctx.asked['static']), ('/Videos/e1/stream.mkv', 'true'));
      expect(ctx.player.picture, isNull);
    });

    test('a player that takes neither gets the file in the end', () async {
      final ctx = _newContext();
      ctx.player.failures.addAll([FakePlayer.refusal, FakePlayer.refusal]);

      await ctx.listen();

      expect(
        [for (final session in ctx.player.sessions) session.uri.path],
        ['/Audio/e1/stream.aac', '/videos/e1/master.m3u8', '/Videos/e1/stream.mkv'],
      );
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('a channel comes with the smallest picture', () async {
      final ctx = _newContext(_newTitle('e1', type: 'TvChannel', isGrowing: true));

      await ctx.listen(ids: ['e1']);

      expect(ctx.opened.path, '/videos/e1/master.m3u8');
      expect(ctx.asked, containsPair('MaxWidth', '$unseenPictureWidth'));
      expect(ctx.player.isSoundAlone, isTrue);
    });
  });

  group('one after the other', () {
    test('the next episode comes by itself, as sound, with nobody asked', () async {
      final ctx = _newContext();
      await ctx.listen();

      await ctx.finishItem();

      expect((ctx.opened.path, ctx.phase, ctx.sut.hasVideo), ('/Audio/e2/stream.aac', QueuePhase.open, false));
    });

    test('nothing follows by itself for someone who switched that off', () async {
      final ctx = _newContext();
      await ctx.allow(isAutoplayOn: false);
      await ctx.listen();

      await ctx.finishItem();

      expect(ctx.phase, QueuePhase.idle);
      expect(ctx.sut.lastPlayed.value?.upNext?.id, 'e2');
    });

    test('what comes before and after an episode is only listened to as well, and no trailer comes first', () async {
      final ctx = _newContext()..addIntro();
      ctx.server.answers['GET /Shows/s1/Episodes'] = {
        'Items': [_newTitle('e2'), _newTitle('e3')],
      };

      await ctx.sut.play(BaseItemDto(_newTitle('e2')).asSound);
      await pumpEventQueue();

      final entries = ctx.sut.queue.state.value.entries;
      expect(entries.map((entry) => entry.item.id), contains('e3'));
      expect(entries.map((entry) => entry.item.isSoundAlone), everyElement(isTrue));
      expect(ctx.server.to('/Items/e2/Intros'), isEmpty);
    });

    test('an episode that fails is not passed over', () async {
      final ctx = _newContext();
      ctx.player.failures.addAll(List.filled(3, 'broken'));

      await ctx.listen();

      expect((ctx.playing, ctx.sut.hasFailed), ('e1', true));
    });
  });

  group('a picture that nobody may see any longer', () {
    /// Has a film with its picture playing, five minutes in.
    Future<TestContext> watch({Map<String, Object?>? title}) async {
      final ctx = _newContext(title);
      await ctx.sut.playAll([
        for (final id in ['e1', 'e2']) BaseItemDto(ctx.server.answers['GET /Items/$id']! as Map<String, Object?>),
      ]);
      await pumpEventQueue();
      await ctx.playUpTo(_minute * 5);
      return ctx;
    }

    test('goes, and the sound goes on where it is, in the same player', () async {
      final ctx = await watch();
      expect(ctx.sut.hasVideo, isTrue);

      ctx.sut.hidePicture();
      await ctx.goOn(unseenPictureLimit - const Duration(seconds: 1));

      expect((ctx.sut.hasVideo, ctx.sut.state.value.item?.isSoundAlone), (false, true));
      expect(ctx.sut.playback.state.value.item?.isSoundAlone, isTrue);
      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.player.current.log, ['prepare', 'play']);
    });

    test('is back at once when that was not for long', () async {
      final ctx = await watch();
      ctx.sut.hidePicture();
      await ctx.goOn(const Duration(seconds: 5));

      ctx.sut.showPicture();
      await ctx.goOn(unseenPictureLimit);

      expect(ctx.sut.hasVideo, isTrue);
      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.player.current.log, ['prepare', 'play']);
    });

    test('does not come in any more after a while, and comes back at the place that the sound has', () async {
      final ctx = await watch();
      ctx.sut.hidePicture();
      final first = ctx.player.current;

      await ctx.wait(unseenPictureLimit);

      expect((ctx.opened.path, first.isClosed), ('/Audio/e1/stream.aac', true));
      expect(ctx.asked, containsPair('startTimeTicks', '${(_minute * 5).inTicks}'));
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);

      await ctx.playUpTo(_minute);
      await ctx.wait(_minute);
      expect(ctx.player.sessions, hasLength(2));
      ctx.sut.showPicture();
      await pumpEventQueue();

      expect((ctx.opened.path, ctx.player.isSoundAlone), ('/Videos/e1/stream.mkv', false));
      expect(ctx.player.picture, isNotNull);
      expect(ctx.player.current.log, ['prepare', 'seek 360', 'play']);
      expect(ctx.sut.hasVideo, isTrue);
    });

    test('still comes in while nobody listens, and where the server makes no sound alone', () async {
      final paused = await watch();
      await paused.sut.pause();
      paused.sut.hidePicture();
      await paused.wait(unseenPictureLimit * 2);
      expect((paused.player.sessions.length, paused.sut.playback.state.value.phase), (1, PlaybackPhase.paused));

      final refused = await watch();
      await refused.allow(canConvertSound: false, canConvertPicture: false);
      refused.sut.hidePicture();
      await refused.goOn(unseenPictureLimit);
      await refused.goOn(unseenPictureLimit);
      expect((refused.player.sessions.length, refused.player.current.isClosed), (1, false));
      expect(refused.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('comes back paused when someone paused the sound meanwhile', () async {
      final ctx = await watch();
      ctx.sut.hidePicture();
      await ctx.wait(unseenPictureLimit);
      await ctx.sut.pause();

      ctx.sut.showPicture();
      await pumpEventQueue();

      expect((ctx.opened.path, ctx.sut.playback.state.value.phase), ('/Videos/e1/stream.mkv', PlaybackPhase.paused));
      expect(ctx.player.current.log, isNot(contains('play')));
    });

    test('never comes when it goes while the film still opens', () async {
      final ctx = _newContext();
      ctx.player.holdPrepare = Completer();
      unawaited(ctx.sut.play(BaseItemDto(_newTitle('e1')), from: _minute));
      await pumpEventQueue();
      final first = ctx.player.current;

      ctx.sut.hidePicture();
      ctx.player.holdPrepare = null;
      await pumpEventQueue();

      expect((first.isClosed, ctx.opened.path, ctx.sut.hasVideo), (true, '/Audio/e1/stream.aac', false));
      expect(ctx.asked, containsPair('startTimeTicks', '${_minute.inTicks}'));
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('never comes when it goes before the server has said what the film is, and a pause stays one', () async {
      final ctx = _newContext();
      unawaited(ctx.sut.play(BaseItemDto(_newTitle('e1')), from: _minute));
      unawaited(ctx.sut.pause());

      ctx.sut.hidePicture();
      await pumpEventQueue();

      expect(ctx.player.sessions.map((session) => session.uri.path), ['/Audio/e1/stream.aac']);
      expect((ctx.sut.hasVideo, ctx.sut.playback.state.value.phase), (false, PlaybackPhase.paused));
    });

    test('goes during a jump, which still ends where it was to', () async {
      final ctx = await watch();
      final hold = ctx.player.current.holdSeek = Completer();
      unawaited(ctx.sut.seekTo(_minute * 9));
      await pumpEventQueue();

      ctx.sut.hidePicture();
      hold.complete();
      ctx.player.current.position = _minute * 9;
      await pumpEventQueue();

      expect((ctx.player.sessions.length, ctx.sut.playback.position.value), (1, _minute * 9));
      expect((ctx.sut.hasVideo, ctx.sut.playback.state.value.phase), (false, PlaybackPhase.playing));
    });

    test('is missing from what follows as well, and that has it back once it may be seen', () async {
      final ctx = await watch();
      ctx.sut.hidePicture();

      await ctx.finishItem();
      expect((ctx.opened.path, ctx.phase, ctx.sut.hasVideo), ('/Audio/e2/stream.aac', QueuePhase.open, false));

      ctx.sut.showPicture();
      await pumpEventQueue();
      expect((ctx.playing, ctx.opened.path, ctx.sut.hasVideo), ('e2', '/Videos/e2/stream.mkv', true));
    });

    test('has the next episode begin at once where that was only announced', () async {
      final ctx = await watch();
      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);

      ctx.sut.hidePicture();
      await pumpEventQueue();

      expect((ctx.playing, ctx.opened.path), ('e2', '/Audio/e2/stream.aac'));
    });

    test('is nothing that a channel is tuned in again for', () async {
      final ctx = await watch(title: _newTitle('e1', type: 'TvChannel', isGrowing: true));

      ctx.sut.hidePicture();
      await ctx.goOn(unseenPictureLimit);
      ctx.sut.showPicture();
      await ctx.goOn(unseenPictureLimit);

      expect((ctx.player.sessions.length, ctx.sut.hasVideo), (1, true));
    });

    test('stays away from what was begun for its sound alone', () async {
      final ctx = _newContext();
      await ctx.listen();

      ctx.sut.hidePicture();
      ctx.sut.showPicture();
      await ctx.wait(unseenPictureLimit);

      expect((ctx.player.sessions.length, ctx.sut.hasVideo), (1, false));
    });

    test('comes with what was begun for its sound, and with what follows, once somebody asks for it', () async {
      final ctx = _newContext();
      await ctx.listen(from: _minute);
      ctx.sut.hidePicture();
      expect(ctx.sut.canWatch, isFalse);
      ctx.sut
        ..watch()
        ..showPicture();
      expect((ctx.sut.canWatch, ctx.sut.hasVideo), (true, false));

      ctx.sut.watch();
      await pumpEventQueue();

      expect((ctx.sut.canWatch, ctx.sut.hasVideo, ctx.opened.path), (false, true, '/Videos/e1/stream.mkv'));
      expect(ctx.player.current.log, ['prepare', 'seek 60', 'play']);
      expect(ctx.sut.queue.state.value.entries.map((entry) => entry.item.isHeard), [false, false]);
    });

    test('waits for somebody to ask for it where it is only offered, also with what follows', () async {
      final ctx = await watch();
      ctx.sut.hidePicture();

      ctx.sut.offerPicture();
      expect((ctx.sut.canWatch, ctx.sut.hasVideo), (true, false));
      await ctx.sut.next();
      await pumpEventQueue();
      expect((ctx.sut.state.value.item?.id, ctx.sut.canWatch, ctx.sut.hasVideo), ('e2', true, false));

      ctx.sut.watch();
      await pumpEventQueue();
      expect((ctx.sut.canWatch, ctx.sut.hasVideo), (false, true));
    });

    test('is there at once with what somebody begins after it was offered', () async {
      final ctx = await watch();
      ctx.sut
        ..hidePicture()
        ..offerPicture();

      await ctx.sut.play(BaseItemDto(ctx.server.answers['GET /Items/e2']! as Map<String, Object?>));
      await pumpEventQueue();

      expect(ctx.sut.hasVideo, isTrue);
    });

    test('stays where it is when it is offered and was never hidden', () async {
      final ctx = await watch();

      ctx.sut.offerPicture();

      expect((ctx.sut.canWatch, ctx.sut.hasVideo), (false, true));
    });

    test('changes nothing where nothing plays', () async {
      final ctx = _newContext();

      ctx.sut.hidePicture();
      ctx.sut.showPicture();
      await pumpEventQueue();

      expect(ctx.sut.isIdle, isTrue);
      expect(ctx.player.sessions, isEmpty);
    });
  });

  test('a channel after the sound of a film comes as channels do', () async {
    final ctx = _newContext();
    ctx.server.answers['GET /Items/e2'] = _newTitle('e2', type: 'TvChannel', isGrowing: true);
    await ctx.listen();

    await ctx.sut.play(BaseItemDto(_newTitle('e2', type: 'TvChannel', isGrowing: true)));
    await pumpEventQueue();

    final body = ctx.server.to('/Items/e2/PlaybackInfo').single.body! as Map<String, Object?>;
    expect(body['EnableDirectPlay'], isFalse);
  });
}
