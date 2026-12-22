import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'playback_test.dart' show TestContext;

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
}
