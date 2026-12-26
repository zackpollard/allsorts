import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'growing_session_test.dart' show FakeRelay;
import 'playback_test.dart' show TestContext;

void main() {
  const minute = Duration(minutes: 1);

  /// Two minutes of a programme have come in. It started [ago] and takes half an hour.
  Future<(TestContext, ProgrammeTimes)> newBroadcast(
    BaseItemKind type, {
    required Duration ago,
    Duration? recorded,
  }) async {
    final relay = FakeRelay()..seconds = List.filled(40, 3);
    final ctx = TestContext(
      relay: relay,
      playbackInfo: {
        'PlaySessionId': 'session1',
        'MediaSources': [
          {'Id': 'live1', 'IsInfiniteStream': true, 'TranscodingUrl': '/videos/item1/master.m3u8'},
        ],
      },
    );
    final start = ctx.now.subtract(ago);
    final times = (start: start, end: start.add(minute * 30));
    await ctx.sut.start(
      BaseItemDto.of(
        id: 'item1',
        type: type,
        mediaType: MediaType.video,
        startDate: times.start,
        endDate: times.end,
        dateCreated: recorded == null ? null : ctx.now.subtract(recorded),
        mediaSources: [MediaSourceInfo.of(id: 'item1', type: MediaSourceType.placeholder)],
      ),
    );
    // The first tick asks how much there is.
    await ctx.advance(Duration.zero);
    await ctx.advance(Duration.zero);
    expect(ctx.sut.reach.value, minute * 2);
    return (ctx, times);
  }

  test('covers a whole video', () async {
    final ctx = TestContext();
    await ctx.sut.start(ctx.item);

    final span = TimelineSpan.of(ctx.sut, now: ctx.now);

    expect((span.start, span.end), (Duration.zero, ctx.sut.state.value.duration));
    expect(span.shareOf(span.end * 0.25), 0.25);
    expect((span.shareOf(-minute), span.shareOf(span.end + minute)), (0, 1));
    expect(span.placeAt(0.25), span.end * 0.25);
    expect(const TimelineSpan(start: minute, end: Duration(minutes: 5)).placeAt(0.5), minute * 3);
  });

  for (final (name, ago, end) in [
    ('a recording that started with its programme', minute * 2, minute * 30),
    ('a recording that started a little early', minute, minute * 31),
    ('a recording that missed the first part', minute * 12, minute * 20),
    ('a recording that runs late', minute * 40, minute * 2),
  ]) {
    test('covers all there will be of $name', () async {
      final (ctx, _) = await newBroadcast(BaseItemKind.recording, ago: ago);

      final span = TimelineSpan.of(ctx.sut, now: ctx.now);

      expect((span.start, span.end), (Duration.zero, end));
    });
  }

  test('goes by what there is when the server does not know when the recording began', () async {
    final sinceYearOne = TestContext().now.difference(DateTime.utc(1));
    final (ctx, _) = await newBroadcast(BaseItemKind.recording, ago: minute * 12, recorded: sinceYearOne);

    final span = TimelineSpan.of(ctx.sut, now: ctx.now);

    expect((span.start, span.end), (Duration.zero, minute * 20));
  });

  test('covers all there will be of a recording that the server is still handing over', () async {
    final (ctx, _) = await newBroadcast(BaseItemKind.recording, ago: minute * 15, recorded: minute * 12);

    final span = TimelineSpan.of(ctx.sut, now: ctx.now);

    expect((span.start, span.end), (Duration.zero, minute * 27));
  });

  test('trusts what there is of a recording more than when the server noticed it', () async {
    final (ctx, _) = await newBroadcast(BaseItemKind.recording, ago: minute * 2, recorded: minute);

    final span = TimelineSpan.of(ctx.sut, now: ctx.now);

    expect((span.start, span.end), (Duration.zero, minute * 30));
  });

  test('covers what there is of a recording once all of it is there', () async {
    final (ctx, _) = await newBroadcast(BaseItemKind.recording, ago: minute * 2);
    (ctx.relay! as FakeRelay).isComplete = true;
    ctx.now = ctx.now.add(growingListLifetime);
    await ctx.sut.tick();
    await ctx.sut.tick();

    final span = TimelineSpan.of(ctx.sut, now: ctx.now);

    expect((span.start, span.end), (Duration.zero, minute * 2));
    expect((ctx.sut.isComingIn, ctx.sut.isBehind, ctx.sut.isAtLive), (false, false, false));
  });

  test('covers the programme on a channel, however little of it there is', () async {
    final (ctx, times) = await newBroadcast(BaseItemKind.tvChannel, ago: minute * 12);

    final span = TimelineSpan.of(ctx.sut, now: ctx.now, programme: times);
    expect((span.start, span.end), (-minute * 10, minute * 20));

    final without = TimelineSpan.of(ctx.sut, now: ctx.now);
    expect((without.start, without.end), (Duration.zero, minute * 2));
  });

  test('covers the programme on a channel that is still opening', () async {
    final ctx = TestContext(
      relay: FakeRelay(),
      playbackInfo: {
        'PlaySessionId': 'session1',
        'MediaSources': [
          {'Id': 'live1', 'IsInfiniteStream': true, 'TranscodingUrl': '/videos/item1/master.m3u8'},
        ],
      },
    );
    await ctx.sut.start(
      BaseItemDto.of(
        id: 'item1',
        type: BaseItemKind.tvChannel,
        mediaType: MediaType.video,
        mediaSources: [MediaSourceInfo.of(id: 'item1', type: MediaSourceType.placeholder)],
      ),
    );
    final times = (start: ctx.now.subtract(minute * 12), end: ctx.now.add(minute * 18));

    final span = TimelineSpan.of(ctx.sut, now: ctx.now, programme: times);

    expect((span.start, span.end), (-minute * 12, minute * 18));
  });

  test('has no length before anything has come in', () {
    final span = TimelineSpan.of(TestContext().sut, now: DateTime(2026));

    expect((span.end, span.shareOf(minute)), (Duration.zero, 0));
  });
}
