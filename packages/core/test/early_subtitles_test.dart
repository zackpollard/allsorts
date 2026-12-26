import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'playback_test.dart' show TestContext;

const _words = '/Videos/item1/source1/Subtitles/3/0/Stream.js';

extension on TestContext {
  void work(Map<String, Object?>? transcoding) => server.answers['GET /Sessions'] = [
    {'Id': 'someone', 'TranscodingInfo': ?transcoding},
  ];
}

void main() {
  /// With a player that keeps the subtitles inside the file to itself, unless it hands out those [inside].
  Future<TestContext> newPlaying({List<InnerTrack> inside = const []}) async {
    final ctx = TestContext()
      ..work(null)
      ..player.inside = inside;
    await ctx.sut.start(ctx.item);
    return ctx;
  }

  test('subtitles are asked for before somebody turns them on, once for a video', () async {
    final ctx = await newPlaying();

    await ctx.sut.expectSubtitles();
    await ctx.sut.expectSubtitles();

    expect(ctx.files.asked, [_words]);
  });

  test('of pictures and words the server is asked for words, which are the least to send', () async {
    final ctx = await newPlaying();

    await ctx.sut.expectSubtitles(isUsual: isPgs);

    expect(ctx.files.asked, [_words]);
  });

  test('a server that converts a video is left alone, and asked later', () async {
    final ctx = await newPlaying();
    ctx.work({'VideoCodec': 'h264', 'IsVideoDirect': false});
    await ctx.sut.expectSubtitles();
    expect(ctx.files.asked, isEmpty);

    ctx.work({'VideoCodec': 'h264', 'IsVideoDirect': true, 'IsAudioDirect': false});
    await ctx.sut.expectSubtitles();

    expect(ctx.files.asked, [_words]);
  });

  test('a server that does not say what it does is left alone', () async {
    final ctx = await newPlaying();
    ctx.server.answers.remove('GET /Sessions');

    await ctx.sut.expectSubtitles();

    expect(ctx.files.asked, isEmpty);
  });

  test('nothing is asked for where nobody would read them', () async {
    final ctx = await newPlaying();

    await ctx.sut.expectSubtitles(isUsual: (stream) => stream.language == 'eng');

    expect(ctx.files.asked, isEmpty);
  });

  test('nothing is asked for that the player hands out', () async {
    final ctx = await newPlaying(
      inside: const [
        (kind: SubtitleKind.text, language: null),
        (kind: null, language: null),
        (kind: SubtitleKind.styled, language: 'da'),
        (kind: SubtitleKind.pictures, language: null),
      ],
    );

    await ctx.sut.expectSubtitles();

    expect(ctx.files.asked, isEmpty);
  });

  test('pictures that only the server has are asked for by the menu, not where words will do', () async {
    final ctx = await newPlaying(
      inside: const [
        (kind: SubtitleKind.text, language: null),
        (kind: null, language: null),
        (kind: SubtitleKind.styled, language: 'da'),
        (kind: null, language: null),
      ],
    );
    await ctx.sut.expectSubtitles(isUsual: (stream) => stream.language == null);
    expect(ctx.files.asked, isEmpty);

    await ctx.sut.expectSubtitles();

    expect(ctx.files.asked, [_words]);
  });

  test('nothing is asked for while others of the video come from the server', () async {
    final ctx = await newPlaying();
    ctx.files.hold = (_) => Completer<void>().future;
    unawaited(ctx.sut.selectSubtitle(6));
    await ctx.settle();

    await ctx.sut.expectSubtitles();

    expect(ctx.files.asked, ['/Videos/item1/source1/Subtitles/6/Stream.pgssub']);
  });

  test('an answer that takes too long is no trouble', () async {
    final ctx = await newPlaying();
    ctx.files.failure = const ServerUnreachable('No answer in time');

    await ctx.sut.expectSubtitles();

    expect([...ctx.notices, ...ctx.logger.errors], isEmpty);
  });
}
