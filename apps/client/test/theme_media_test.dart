import 'package:client/screens/details/season_screen.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

/// Longer than a theme waits, and fades.
const _aWhile = Duration(seconds: 5);

Map<String, Object?> _newTheme(String owner, {bool isVideo = false}) => {
  isVideo ? 'ThemeVideosResult' : 'ThemeSongsResult': {
    'OwnerId': owner,
    'Items': [
      {
        'Id': 'theme-$owner',
        'MediaType': isVideo ? 'Video' : 'Audio',
        'MediaSources': [
          {
            'Id': 'theme-$owner',
            'Container': isVideo ? 'mkv' : 'mp3',
            'MediaStreams': [
              isVideo ? {'Type': 'Video', 'Codec': 'h264'} : {'Type': 'Audio', 'Codec': 'aac'},
            ],
          },
        ],
      },
    ],
  },
};

Future<TestContext> _openFilm(WidgetTester tester, {bool isVideo = false}) async {
  final ctx = await TestContext.onPageOf(
    tester,
    newFilm(1),
    {
      'GET /Items/m1/ThemeMedia': _newTheme('m1', isVideo: isVideo),
      'GET /Items/m50/ThemeMedia': _newTheme('m50', isVideo: isVideo),
    },
    (person) => person
      ..hasThemeSongs.value = true
      ..hasThemeVideos.value = true,
  );
  await ctx.settle(_aWhile);
  expect(find.byType(DetailsScreen), findsOneWidget);
  return ctx;
}

void main() {
  testWidgets('a page plays its theme until it is left', (tester) async {
    final ctx = await _openFilm(tester);
    final theme = ctx.platform.player.sessions.single;
    expect(theme.log.last, 'volume 0.50');

    await ctx.back();
    await ctx.settle(_aWhile);

    expect(theme.log.sublist(theme.log.length - 2), ['volume 0.00', 'close']);
    await ctx.finish();
  });

  testWidgets('another page on top brings its own, and the first one comes back', (tester) async {
    final ctx = await _openFilm(tester);

    // Past the choice of audio, to the first film like it.
    await ctx.press([down, down, select]);
    await ctx.settle(_aWhile);
    expect(ctx.platform.player.sessions, hasLength(2));
    expect(ctx.platform.player.sessions.first.log.last, 'close');
    expect(ctx.platform.player.sessions.last.log.last, 'volume 0.50');
    await ctx.back();
    await ctx.settle(_aWhile);

    expect(ctx.platform.player.sessions, hasLength(3));
    expect(ctx.platform.player.sessions.last.log.last, 'volume 0.50');
    await ctx.finish();
  });

  testWidgets('goes on from a series to its season', (tester) async {
    const season = {'Id': 'season', 'Name': 'Season 1', 'Type': 'Season', 'SeriesId': 'series'};
    final ctx = await TestContext.onPageOf(
      tester,
      const {'Id': 'series', 'Name': 'Harbour', 'Type': 'Series'},
      {
        'GET /Items/season': season,
        'GET /Shows/series/Seasons': newPage(const [season]),
        'GET /Shows/series/Episodes': newPage([newFilm(1)]),
        for (final id in ['series', 'season']) 'GET /Items/$id/ThemeMedia': _newTheme('series'),
      },
      (person) => person.hasThemeSongs.value = true,
    );
    await ctx.settle(_aWhile);

    await ctx.press([down, select]);
    expect(find.byType(SeasonScreen), findsOneWidget);
    await ctx.settle(_aWhile);

    expect(ctx.platform.player.sessions.single.log.last, 'volume 0.50');
    await ctx.finish();
  });

  testWidgets('a film silences it, and leaving the film does not start it again', (tester) async {
    final ctx = await _openFilm(tester);

    await ctx.press([select]);
    expect(ctx.platform.player.sessions.first.log.last, 'close');
    expect(ctx.platform.player.sessions.last.log, contains('play'));
    await ctx.back();
    await ctx.back();
    await ctx.settle(_aWhile);

    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(ctx.platform.player.sessions, hasLength(2));
    await ctx.finish();
  });

  testWidgets('it stops when the app is hidden', (tester) async {
    final ctx = await _openFilm(tester);

    hideApp(tester);
    await ctx.settle();

    expect(ctx.platform.player.sessions.single.log.last, 'close');
    showApp(tester);
    await ctx.finish();
  });

  testWidgets('it stops under the screensaver', (tester) async {
    final ctx = await _openFilm(tester);

    ctx.services.idle.rest();
    await ctx.settle(_aWhile);

    expect(ctx.platform.player.sessions.single.log.last, 'close');
    await ctx.finish();
  });

  testWidgets('a video shows behind the page only while it plays', (tester) async {
    final ctx = await _openFilm(tester, isVideo: true);
    expect(find.byKey(const ValueKey('video')), findsOneWidget);

    ctx.platform.player.sessions.single.sink.add(const PlayerEnded());
    await ctx.settle();

    expect(find.byKey(const ValueKey('video')), findsNothing);
    await ctx.finish();
  });
}
