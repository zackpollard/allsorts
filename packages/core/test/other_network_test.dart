import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'music_playback_test.dart' show newSong;
import 'queue_player_test.dart' show TestContext, newItem;

const _place = Duration(minutes: 8);
const NetworkWay _mobile = (kind: NetworkKind.costly, id: 'mobile');
const NetworkWay _otherMobile = (kind: NetworkKind.costly, id: 'other');
const NetworkWay _cafe = (kind: NetworkKind.free, id: 'cafe');
const NetworkWay _nothing = (kind: NetworkKind.none, id: '');

extension on TestContext {
  Future<void> play({int? bitrate, String id = 'e1'}) async {
    final item = newItem(id);
    final [source as Map<String, Object?>] = item['MediaSources']! as List<Object?>;
    item['MediaSources'] = [
      {...source, 'Bitrate': bitrate},
    ];
    server.answers
      ..['GET /Items/$id'] = item
      ..['POST /Items/$id/PlaybackInfo'] = {'PlaySessionId': id, 'MediaSources': item['MediaSources']};
    setHome(isAtHome: true);
    await sut.play(BaseItemDto(item));
    await playUpTo(_place);
  }

  Future<void> playSongs() async {
    final songs = [newSong(1), newSong(2)];
    for (final song in songs) {
      server.answers
        ..['GET /Items/${song['Id']}'] = song
        ..['POST /Items/${song['Id']}/PlaybackInfo'] = {
          'PlaySessionId': song['Id'],
          'MediaSources': song['MediaSources'],
        };
    }
    setHome(isAtHome: true);
    await sut.playAll([for (final song in songs) BaseItemDto(song)]);
    await playUpTo(const Duration(minutes: 1));
  }

  void setHome({required bool isAtHome}) => server.answers['GET /System/Endpoint'] = {'IsInNetwork': isAtHome};

  /// The address of the server stays the same.
  Future<void> goTo(NetworkWay way, {bool isAtHome = false}) async {
    setHome(isAtHome: isAtHome);
    network.way.value = way;
    await pumpEventQueue();
  }

  /// Nothing comes in any more.
  Future<void> breakLine() async {
    await wait(standstillLimit);
    await pumpEventQueue();
  }

  List<Object?> get limits => [
    for (final request in server.to('/Items/$playing/PlaybackInfo'))
      (request.body! as Map<String, Object?>)['MaxStreamingBitrate'],
  ];

  Iterable<ApiRequest> get speedTests => server.to('/Playback/BitrateTest');
}

void main() {
  const best = 120000000;

  group('a video', () {
    test('goes on at the same place, with less where every byte costs something, and as before at home', () async {
      final ctx = TestContext();
      await ctx.play();

      await ctx.goTo(_mobile);
      expect(ctx.limits, [best, costlyBitrate]);
      expect(ctx.player.current.log, contains('seek ${_place.inSeconds}'));
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);

      await ctx.goTo(_cafe, isAtHome: true);
      expect(ctx.limits, [best, costlyBitrate, best]);
      expect(ctx.player.current.log, contains('seek ${_place.inSeconds}'));
      expect(ctx.speedTests, isEmpty);
    });

    test('that needs less anyway goes on as it is', () async {
      final ctx = TestContext();
      await ctx.play(bitrate: 2000000);

      await ctx.goTo(_mobile);

      expect(ctx.player.sessions, hasLength(1));
    });

    test('goes on as it is from one line that costs something to another', () async {
      final ctx = TestContext();
      await ctx.play();
      await ctx.goTo(_mobile);

      await ctx.goTo(_otherMobile);

      expect(ctx.player.sessions, hasLength(2));
    });

    test('keeps on another line that costs something what the one before has shown, and begins anew at home', () async {
      final ctx = TestContext();
      await ctx.play();
      await ctx.goTo(_mobile);
      // As if the line had carried more by then.
      await ctx.sut.playback.adaptTo((chosen: null, measured: 6000000, automatic: mostCostlyBitrate, custom: null));
      final before = ctx.player.sessions.length;

      await ctx.goTo(_otherMobile);
      expect(ctx.player.sessions, hasLength(before));
      await ctx.goTo(_cafe, isAtHome: true);

      expect(ctx.limits.last, best);
      expect(ctx.sut.playback.state.value.quality, Quality.best);
    });

    test('keeps to the file when someone insisted on it', () async {
      final ctx = TestContext();
      await ctx.play();
      await ctx.sut.selectDelivery(Delivery.original);
      final before = ctx.player.sessions.length;

      await ctx.goTo(_mobile);

      expect(ctx.player.sessions, hasLength(before));
    });

    test('is not tried out along a free line while it comes in, only once it does not', () async {
      final ctx = TestContext();
      await ctx.play();
      ctx.server.answers['GET /Playback/BitrateTest'] = () {
        ctx.now = ctx.now.add(const Duration(seconds: 1));
        return null;
      };

      await ctx.goTo(_cafe);
      expect((ctx.player.sessions.length, ctx.speedTests.length), (1, 0));
      await ctx.breakLine();

      expect(ctx.limits, [best, 8000000 * usableSpeed]);
      expect(ctx.player.current.log, contains('seek ${_place.inSeconds}'));
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    });

    test('is opened again without delay when the line before breaks off, and gets no worse', () async {
      final ctx = TestContext();
      await ctx.play();
      await ctx.goTo(_cafe, isAtHome: true);
      expect(ctx.player.sessions, hasLength(1));

      await ctx.breakLine();

      expect(ctx.limits, [best, best]);
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
      // Only once.
      await ctx.wait(standstillLimit);
      expect(ctx.player.sessions, hasLength(2));
    });

    test('stays paused, and where it is', () async {
      final ctx = TestContext();
      await ctx.play();
      await ctx.sut.pause();

      await ctx.goTo(_mobile);

      expect(ctx.limits.last, costlyBitrate);
      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);
      expect(ctx.sut.playback.position.value, _place);
    });

    test('is not opened while the app is out of sight, and has the right quality afterwards', () async {
      final ctx = TestContext();
      await ctx.play();
      await ctx.sut.suspend();
      final before = ctx.player.sessions.length;

      await ctx.goTo(_mobile);
      expect(ctx.player.sessions, hasLength(before));
      ctx.sut.resume();
      await ctx.sut.unpause();
      await pumpEventQueue();

      expect(ctx.limits.last, costlyBitrate);
    });

    test('that is being opened while someone leaves the house does not begin as at home', () async {
      final ctx = TestContext();
      final answer = Completer<Object?>();
      ctx.server.answers['GET /Items/e1'] = answer;
      ctx.setHome(isAtHome: true);
      final play = ctx.sut.play(BaseItemDto(newItem('e1')));
      await pumpEventQueue();

      await ctx.goTo(_mobile);
      answer.complete(newItem('e1'));
      await play;

      expect(ctx.limits.last, costlyBitrate);
      expect(ctx.player.sessions, hasLength(1));
    });

    test('is not opened again once it was stopped', () async {
      final ctx = TestContext();
      await ctx.play();
      await ctx.sut.stop();

      await ctx.goTo(_mobile);

      expect(ctx.player.sessions, hasLength(1));
    });

    test('that was cut off goes on as soon as there is a network again', () async {
      final ctx = TestContext();
      await ctx.play();
      final info = ctx.server.answers['POST /Items/e1/PlaybackInfo'];
      ctx.server.answers
        ..['GET /Users/Me'] = const ServerUnreachable('')
        ..['POST /Items/e1/PlaybackInfo'] = const ServerUnreachable('');
      await ctx.goTo(_nothing);
      expect(ctx.player.sessions, hasLength(1));
      await ctx.wait(stallLimit);
      expect(ctx.sut.playback.state.value.problem, PlaybackProblem.serverUnreachable);

      ctx.server.answers
        ..['GET /Users/Me'] = {'Id': 'u1'}
        ..['POST /Items/e1/PlaybackInfo'] = info;
      await ctx.goTo(_mobile);
      await ctx.wait(Duration.zero);

      expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
      expect(ctx.limits.last, costlyBitrate);
      expect(ctx.player.current.log, contains('seek ${_place.inSeconds}'));
    });
  });

  group('a song', () {
    test('plays to its end as it is, and the next one has the quality of the new line', () async {
      final ctx = TestContext(type: 'Audio')..device.musicQualityCostly.value = const Quality.upTo(128000);
      await ctx.playSongs();

      await ctx.goTo(_mobile);
      expect(ctx.player.sessions, hasLength(1));
      await ctx.finishItem();

      expect(ctx.playing, 's2');
      expect(ctx.sut.playback.state.value.maxBitrate, 128000);
    });

    test('changes when someone chooses less for where they are, and not for elsewhere', () async {
      final ctx = TestContext(type: 'Audio');
      await ctx.playSongs();

      ctx.device.musicQualityCostly.value = const Quality.upTo(128000);
      await pumpEventQueue();
      expect(ctx.player.sessions, hasLength(1));
      await ctx.goTo(_mobile);
      await ctx.sut.setQuality(const Quality.upTo(192000));
      await pumpEventQueue();

      expect(
        (ctx.device.musicQuality.value, ctx.device.musicQualityCostly.value),
        (Quality.best, const Quality.upTo(192000)),
      );
      expect(ctx.sut.playback.state.value.maxBitrate, 192000);
      expect(ctx.player.sessions, hasLength(2));
    });

    test('is not opened again for a line that carries it, and says that it follows it', () async {
      final ctx = TestContext(type: 'Audio');
      await ctx.playSongs();

      ctx.device.musicQuality.value = Quality.automatic;
      await pumpEventQueue();

      expect(ctx.player.sessions, hasLength(1));
      expect(ctx.sut.playback.state.value.quality, Quality.automatic);
      expect(ctx.speedTests, isEmpty);
    });
  });

  test('nobody is told of the network any more once they have left', () async {
    final ctx = TestContext();
    expect(ctx.network.way.listenerCount, 1);

    await ctx.sut.close();

    expect(ctx.network.way.listenerCount, 0);
  });
}
