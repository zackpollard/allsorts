import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'playback_test.dart' show FakePlayer, TestContext;

const _channel = BaseItemDto({
  'Id': 'item1',
  'Type': 'TvChannel',
  'MediaType': 'Video',
  'MediaSources': [
    {'Id': 'item1', 'Type': 'Placeholder', 'IsInfiniteStream': true},
  ],
});

const _opened = {
  'PlaySessionId': 'session1',
  'MediaSources': [
    {
      'Id': 'live1',
      'LiveStreamId': 'tuner1',
      'IsInfiniteStream': true,
      'Container': 'ts',
      'SupportsDirectPlay': true,
      'TranscodingUrl': '/videos/item1/live.m3u8?ApiKey=token',
    },
  ],
};

class _RefusingPlayer extends FakePlayer {
  int refusals = 1;

  @override
  Future<PlayerSession> open(Uri uri, {Duration? startBuffer}) async =>
      refusals-- > 0 ? throw const PlayerException('busy') : super.open(uri, startBuffer: startBuffer);
}

class _RefusingContext extends TestContext {
  _RefusingContext() : super(playbackInfo: _opened);

  @override
  final player = _RefusingPlayer();
}

void main() {
  test('leaves it to the server which stream a channel has', () async {
    final ctx = TestContext(playbackInfo: _opened);

    await ctx.sut.start(_channel);

    expect(ctx.bodies('/Items/item1/PlaybackInfo').single, isNot(contains('MediaSourceId')));
    expect(ctx.phase, PlaybackPhase.playing);
  });

  test('waits until the server has its tuner back before opening the next channel', () async {
    final ctx = TestContext(playbackInfo: _opened);
    await ctx.sut.start(_channel);
    final answer = Completer<Object?>();
    ctx.server.answers['POST /Sessions/Playing/Stopped'] = answer;

    unawaited(ctx.sut.start(_channel));
    await ctx.settle();
    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
    answer.complete(null);
    await ctx.settle();

    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(2));
  });

  test('has the picture and the sound converted when a channel cannot be played as it is sent', () async {
    final ctx = TestContext(playbackInfo: _opened);
    ctx.player.failures.add('unsupported');

    await ctx.sut.start(_channel);

    expect(ctx.phase, PlaybackPhase.playing);
    expect(
      ctx.player.current.uri.queryParameters,
      allOf(containsPair('allowVideoStreamCopy', 'false'), containsPair('allowAudioStreamCopy', 'false')),
    );
  });

  test('asks for a stream that can be paused, starting with its first piece', () async {
    final ctx = TestContext(playbackInfo: _opened);

    await ctx.sut.start(_channel);

    final request = PlaybackInfoDto(ctx.bodies('/Items/item1/PlaybackInfo').single);
    expect(request.enableDirectPlay, isFalse);
    expect(request.allowVideoStreamCopy, isTrue);
    expect(request.deviceProfile!.transcodingProfiles.first.minSegments, 1);
    expect(ctx.player.current.uri.path, '/videos/item1/live.m3u8');
  });

  test('goes back to the untouched picture when another quality is chosen', () async {
    final ctx = TestContext(playbackInfo: _opened);
    ctx.player.failures.add('unsupported');
    await ctx.sut.start(_channel);

    await ctx.sut.setMaxBitrate(8000000);

    final request = PlaybackInfoDto(ctx.bodies('/Items/item1/PlaybackInfo').last);
    expect((request.enableDirectPlay, request.allowVideoStreamCopy), (false, true));
  });

  group('gives the tuner back', () {
    final isReturned = allOf(containsPair('LiveStreamId', 'tuner1'), containsPair('Failed', true));

    test('when the server tuned in too late', () async {
      final tuning = Completer<Object?>();
      final ctx = TestContext(playbackInfo: tuning);
      unawaited(ctx.sut.start(_channel));
      await ctx.settle();

      await ctx.sut.stop();
      tuning.complete(_opened);
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing/Stopped').single, isReturned);
      expect(ctx.player.sessions, isEmpty);
    });

    test('when the player does not even open', () async {
      final ctx = _RefusingContext();

      await ctx.sut.start(_channel);

      expect(ctx.phase, PlaybackPhase.playing);
      expect(ctx.bodies('/Sessions/Playing/Stopped').single, isReturned);
    });
  });

  test('asks again when the server took long to end the last channel', () async {
    final timers = HeldTimers();
    final stopping = Completer<Object?>();
    final ctx = TestContext(playbackInfo: Sequence([_opened, 500, _opened]));
    ctx.server.answers['POST /Sessions/Playing/Stopped'] = stopping;
    await timers.run(() => ctx.sut.start(_channel));

    unawaited(timers.run(() => ctx.sut.start(_channel)));
    await timers.elapse(tunerReturnLimit);
    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(2));
    expect(ctx.phase, PlaybackPhase.loading);
    stopping.complete(null);
    await ctx.settle();

    expect(ctx.phase, PlaybackPhase.playing);
    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(3));
  });

  test('asks again when the only tuner was still on its way back', () async {
    final tuning = Completer<Object?>();
    final ctx = TestContext(playbackInfo: Sequence([tuning, 500, _opened]));
    unawaited(ctx.sut.start(_channel));
    await ctx.settle();

    unawaited(ctx.sut.start(_channel));
    await ctx.settle();
    expect(ctx.phase, PlaybackPhase.loading);
    tuning.complete(_opened);
    await ctx.settle();

    expect(ctx.phase, PlaybackPhase.playing);
    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(3));
  });

  test('does not ask a second time when nothing else was tuned in', () async {
    final ctx = TestContext(playbackInfo: 500);

    await ctx.sut.start(_channel);

    expect(ctx.phase, PlaybackPhase.failed);
    expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
  });
}
