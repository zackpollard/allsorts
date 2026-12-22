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
}
