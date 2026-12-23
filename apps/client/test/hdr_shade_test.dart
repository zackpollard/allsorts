import 'package:client/components/toasts.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _length = Duration(minutes: 90);

Map<String, Object?> _newFilm({required bool isHdr}) => {
  'Id': 'night',
  'Name': 'Night drive',
  'Type': 'Movie',
  'MediaType': 'Video',
  'RunTimeTicks': _length.inTicks,
  'MediaSources': [
    {
      'Id': 'night',
      'Container': 'mkv',
      'RunTimeTicks': _length.inTicks,
      'SupportsDirectPlay': true,
      'MediaStreams': [
        {
          'Type': 'Video',
          'Index': 0,
          'Codec': 'hevc',
          'VideoRange': isHdr ? 'HDR' : 'SDR',
          'VideoRangeType': isHdr ? 'HDR10' : 'SDR',
        },
      ],
    },
  ],
};

void main() {
  Future<TestContext> play(WidgetTester tester, {required bool isHdr, ShownRange? shown, Size? window}) async {
    final film = _newFilm(isHdr: isHdr);
    final ctx = TestContext(tester, {
      'POST /Items/night/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
    });
    await ctx.start(window: window);
    await ctx.play(film);
    ctx.platform.player.sessions.last
      ..position = const Duration(minutes: 1)
      ..shown = shown;
    await ctx.settle();
    return ctx;
  }

  /// The brightest there is of a colour, which edges of letters are not.
  Future<Color> brightestOf(TestContext ctx, Finder finder) => ctx.brightestIn(ctx.tester.getRect(finder));

  final title = find.text('Night drive');

  testWidgets('what is over a video in HDR is darker, messages and menus included', (tester) async {
    final ctx = await play(tester, isHdr: true);
    final dimmed = Palette.text.r * 0.6;

    expect((await brightestOf(ctx, title)).r, closeTo(dimmed, 0.02));
    ctx.services.toasts.show(const Toast('A message'));
    await ctx.settle();
    expect((await brightestOf(ctx, find.text('A message'))).r, closeTo(dimmed, 0.02));
    await ctx.press([down, right, right, select]);
    expect((await brightestOf(ctx, find.text('More').last)).r, closeTo(dimmed, 0.02));
    await ctx.finish();
  });

  testWidgets('the video itself still shines through where nothing is drawn', (tester) async {
    final ctx = await play(tester, isHdr: true);

    expect((await ctx.brightestIn(const Rect.fromLTWH(100, 100, 50, 50))).a, 0);
    await ctx.finish();
  });

  testWidgets('follows the setting at once, and ends with the video', (tester) async {
    final ctx = await play(tester, isHdr: true);

    ctx.session.preferences.hdrBrightness.value = 30;
    await ctx.settle();
    expect((await brightestOf(ctx, title)).r, closeTo(Palette.text.r * 0.3, 0.02));

    await ctx.back();
    await ctx.back();
    expect(ctx.session.player.isIdle, isTrue);
    expect((await ctx.brightestIn(const Rect.fromLTWH(0, 0, 1200, 675))).r, greaterThan(0.9));
    await ctx.finish();
  });

  for (final (name, isHdr, shown, window) in const [
    ('an ordinary video', false, null, null),
    ('one in HDR that the player converts', true, (range: VideoRangeType.sdr, isConverted: true), null),
    ('one in HDR in a window', true, null, Size(1200, 675)),
  ]) {
    testWidgets('leaves everything as it is over $name', (tester) async {
      final ctx = await play(tester, isHdr: isHdr, shown: shown, window: window);

      expect((await brightestOf(ctx, title)).r, closeTo(Palette.text.r, 0.02));
      await ctx.finish();
    });
  }
}
