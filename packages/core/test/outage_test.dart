import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'queue_player_test.dart' show TestContext, newItem;

const _tick = Duration(milliseconds: 500);
const _place = Duration(minutes: 8);

Map<String, Object?> _newInfo(String id) => {'PlaySessionId': id, 'MediaSources': newItem(id)['MediaSources']};

extension on TestContext {
  /// Plays the first episode, and takes the server away a while into it.
  Future<void> loseServer() async {
    await sut.play(BaseItemDto(newItem('e1')));
    await playUpTo(_place);
    setServer(isUp: false);
    await wait(stallLimit);
  }

  void setServer({required bool isUp}) {
    const gone = ServerUnreachable('');
    server.answers
      ..['GET /Users/Me'] = isUp ? {'Id': 'u1'} : gone
      ..['GET /Items/e2'] = isUp ? newItem('e2') : gone
      ..['POST /Items/e1/PlaybackInfo'] = isUp ? _newInfo('e1') : gone
      ..['POST /Items/e2/PlaybackInfo'] = isUp ? _newInfo('e2') : gone;
  }

  Object? get lastLimit =>
      (server.to('/Items/e1/PlaybackInfo').last.body! as Map<String, Object?>)['MaxStreamingBitrate'];
}

void main() {
  test('a video goes on by itself where it was, as good as before', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    expect(ctx.sut.playback.state.value.problem, PlaybackProblem.serverUnreachable);

    ctx.setServer(isUp: true);
    await ctx.wait(outageCheckInterval);

    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
    expect(ctx.player.current.log, contains('seek ${_place.inSeconds}'));
    expect(ctx.lastLimit, qualitySteps.first);
  });

  test('stays paused when it was, also the next time', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    await ctx.sut.pause();
    ctx.setServer(isUp: true);
    await ctx.wait(outageCheckInterval);
    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);

    await ctx.wait(outageLimit);
    ctx.setServer(isUp: false);
    ctx.player.current.emit(const PlayerFailed('gone'));
    await pumpEventQueue();
    await ctx.wait(outageCheckInterval);
    ctx.setServer(isUp: true);
    await ctx.wait(outageCheckInterval);

    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.paused);
  });

  test('plays when someone presses play before the server is back, whatever they pressed before', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    await ctx.sut.pause();

    ctx.setServer(isUp: true);
    await ctx.sut.unpause();

    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
  });

  test('an episode that could not be fetched still comes', () async {
    final ctx = TestContext();
    await ctx.sut.play(BaseItemDto(newItem('e1')));
    ctx.setServer(isUp: false);
    await ctx.sut.next();
    expect(ctx.phase, QueuePhase.failed);

    ctx.setServer(isUp: true);
    await ctx.wait(outageCheckInterval);

    expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e2', PlaybackPhase.playing));
  });

  test('an episode that could not be fetched stays paused when someone pressed pause meanwhile', () async {
    final ctx = TestContext();
    await ctx.sut.play(BaseItemDto(newItem('e1')));
    ctx.setServer(isUp: false);
    await ctx.sut.next();
    await ctx.sut.pause();
    ctx.setServer(isUp: true);

    await ctx.wait(outageCheckInterval);
    expect((ctx.playing, ctx.sut.playback.state.value.phase), ('e2', PlaybackPhase.paused));

    await ctx.sut.unpause();
    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
  });

  test('nothing changes on screen for as long as it lasts', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    ctx.sut.playback.state.listen((_) => fail('Tried again'));

    for (var tries = 1; tries <= 5; tries++) {
      expect(ctx.server.to('/Users/Me'), hasLength(tries));
      await ctx.wait(outageCheckInterval - _tick);
      expect(ctx.server.to('/Users/Me'), hasLength(tries));
      await ctx.wait(_tick);
    }
  });

  test('nobody is asked twice at once', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    ctx.server.answers['GET /Users/Me'] = Completer<Object?>();

    await ctx.wait(outageCheckInterval);
    await ctx.wait(outageCheckInterval);

    expect(ctx.server.to('/Users/Me'), hasLength(2));
  });

  test('a video does not start when nobody expects it any more', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    await ctx.wait(outageCheckInterval);

    ctx.setServer(isUp: true);
    await ctx.wait(outageLimit);

    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.failed);
  });

  test('a video does not start while the app is out of sight', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    await ctx.sut.suspend();

    ctx.setServer(isUp: true);
    await ctx.wait(outageCheckInterval);
    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.failed);
    ctx.sut.resume();
    await ctx.wait(outageCheckInterval);

    expect(ctx.sut.playback.state.value.phase, PlaybackPhase.playing);
  });

  test('something else chosen meanwhile stays', () async {
    final ctx = TestContext();
    await ctx.loseServer();
    final answer = Completer<Object?>();
    ctx.server.answers['GET /Users/Me'] = answer;
    await ctx.wait(outageCheckInterval);

    ctx.server.answers['GET /Items/e2'] = 404;
    await ctx.sut.next();
    answer.complete({'Id': 'u1'});
    await pumpEventQueue();

    expect((ctx.sut.state.value.item?.id, ctx.phase), ('e2', QueuePhase.failed));
    expect(ctx.server.to('/Items/e2'), hasLength(1));
  });

  test('a video that cannot be played is not tried again', () async {
    final ctx = TestContext();
    ctx.server.answers['GET /Items/e1'] = 404;
    await ctx.sut.play(BaseItemDto(newItem('e1')));

    await ctx.wait(outageCheckInterval);

    expect(ctx.server.to('/Items/e1'), hasLength(1));
  });

  test('what a server that is there takes too long to open is not asked for again', () async {
    final ctx = TestContext();
    final timers = HeldTimers();
    ctx.setServer(isUp: true);
    ctx.server.answers['POST /Items/e1/PlaybackInfo'] = Completer<Object?>();
    unawaited(timers.run(() => ctx.sut.play(BaseItemDto(newItem('e1')))));
    await timers.elapse(openingLimit);

    await timers.run(() => ctx.wait(outageCheckInterval));

    final PlaybackState(:phase, :problem) = ctx.sut.playback.state.value;
    expect((phase, problem), (PlaybackPhase.failed, PlaybackProblem.unplayable));
    expect(ctx.server.to('/Items/e1/PlaybackInfo'), hasLength(1));
  });

  test('the intro is offered in a video that could not start at first', () async {
    final ctx = TestContext();
    final source = (newItem('e1')['MediaSources']! as List<Map<String, Object?>>).single;
    ctx.setServer(isUp: false);
    ctx.server.answers
      ..['GET /Items/e1'] = {
        ...newItem('e1'),
        'MediaSources': [
          {...source, 'HasSegments': true},
        ],
      }
      ..['GET /MediaSegments/e1'] = const ServerUnreachable('');
    await ctx.sut.play(BaseItemDto(newItem('e1')));

    ctx.setServer(isUp: true);
    ctx.server.answers['GET /MediaSegments/e1'] = {
      'Items': [
        {'Type': 'Intro', 'StartTicks': 0, 'EndTicks': const Duration(minutes: 1).inTicks},
      ],
    };
    await ctx.wait(outageCheckInterval);
    await ctx.playUpTo(const Duration(seconds: 1));

    expect(ctx.sut.offer.value, isA<SkipOffer>());
  });
}
