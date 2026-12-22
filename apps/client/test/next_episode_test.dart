import 'package:client/components/item_card.dart';
import 'package:client/components/row_list.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/details/season_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

const _length = Duration(minutes: 20);

/// A series with two seasons of three episodes. What is stopped near its end counts as watched, as on a real server.
class _Series {
  final _watched = <String>{};

  Map<String, Object?> episode(String id) => {
    'Id': id,
    'Name': 'Chapter $id',
    'Type': 'Episode',
    'SeriesId': 'series',
    'SeasonId': 'season${id[1]}',
    'ParentIndexNumber': int.parse(id[1]),
    'IndexNumber': int.parse(id[2]),
    'RunTimeTicks': _length.inTicks,
    'MediaSources': [
      {'Id': id, 'Container': 'mkv', 'RunTimeTicks': _length.inTicks, 'SupportsDirectPlay': true},
    ],
    'UserData': {'Played': _watched.contains(id)},
  };

  static const _ids = ['e11', 'e12', 'e13', 'e21', 'e22', 'e23'];

  static Map<String, Object?> _season(int number) => {
    'Id': 'season$number',
    'Name': 'Season $number',
    'Type': 'Season',
    'SeriesId': 'series',
  };

  Object? _list(ApiRequest request) {
    final query = request.uri.queryParameters;
    final all = [
      for (final id in _ids)
        if (query['seasonId'] == null || query['seasonId'] == 'season${id[1]}') episode(id),
    ];
    return newPage([
      ...all.skipWhile((episode) => query['startItemId'] != null && episode['Id'] != query['startItemId']),
    ]);
  }

  Object? _onStopped(ApiRequest request) {
    if (request.body case {
      'ItemId': final String id,
      'PositionTicks': final int ticks,
    } when ticks > _length.inTicks * watchedShare) {
      _watched.add(id);
    }
    return null;
  }

  late final Map<String, Object?> answers = {
    'GET /Shows/series/Seasons': newPage([_season(1), _season(2)]),
    'GET /Shows/series/Episodes': _list,
    'POST /Sessions/Playing/Stopped': _onStopped,
    for (final number in [1, 2]) 'GET /Items/season$number': _season(number),
    for (final id in _ids) ...{
      'GET /Items/$id': (ApiRequest _) => episode(id),
      'POST /Items/$id/PlaybackInfo': {'MediaSources': episode(id)['MediaSources']},
    },
  };
}

void main() {
  /// Lets the video that is on run up to here.
  Future<void> watch(TestContext ctx, Duration position) async {
    ctx.platform.player.sessions.last.position = position;
    await ctx.settle();
  }

  Future<void> watchToEnd(TestContext ctx) async {
    await watch(ctx, _length);
    ctx.platform.player.sessions.last.sink.add(const PlayerEnded());
    await ctx.settle();
  }

  String? started(TestContext ctx) =>
      (ctx.server.to('/Sessions/Playing').last.body! as Map<String, Object?>)['ItemId'] as String?;

  String? highlightedCard(WidgetTester tester) =>
      tester.widgetList<ItemCard>(find.byType(ItemCard)).where((card) => card.isFocused).firstOrNull?.item.id;

  int highlightedRow(WidgetTester tester) => tester.widget<RowList>(find.byType(RowList)).index;

  group('the page of an episode', () {
    testWidgets('has the next one ready after playing', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _Series().episode('e11'), _Series().answers);
      expect(find.text('Play S1 E2'), findsNothing);

      await ctx.press([select]);
      await watch(ctx, const Duration(minutes: 19));
      await ctx.press([LogicalKeyboardKey.mediaStop]);

      expect(find.text('Play S1 E2'), findsOneWidget);
      await ctx.press([select]);
      expect(started(ctx), 'e12');
      await ctx.finish();
    });

    testWidgets('goes on after the last of several, with the button and the play key', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _Series().episode('e12'), _Series().answers);
      await ctx.press([select]);
      await watchToEnd(ctx);
      await ctx.press([select]);
      await watchToEnd(ctx);
      await ctx.press([select]);
      expect(started(ctx), 'e21');
      await watch(ctx, const Duration(minutes: 5));
      await ctx.press([LogicalKeyboardKey.mediaStop]);

      expect(find.byType(DetailsScreen), findsOneWidget);
      expect(find.text('Resume S2 E1'), findsOneWidget);
      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(started(ctx), 'e21');
      expect(ctx.platform.player.sessions.last.log, contains('seek 300'));
      await ctx.finish();
    });

    testWidgets('stays on the button to play when it was left halfway', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _Series().episode('e11'), _Series().answers);
      await ctx.press([select]);
      await watch(ctx, const Duration(minutes: 5));
      await ctx.press([LogicalKeyboardKey.mediaStop]);

      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Play S1 E2'), findsNothing);
      await ctx.finish();
    });

    testWidgets('offers the next one beside Play when it was watched before', (tester) async {
      final series = _Series().._watched.add('e12');
      final ctx = await TestContext.onPageOf(tester, series.episode('e12'), series.answers);

      expect(find.text('Play S1 E3'), findsOneWidget);
      await ctx.press([select]);

      expect(started(ctx), 'e12');
      await ctx.finish();
    });

    testWidgets('leaves the highlight alone when it is marked by hand', (tester) async {
      final series = _Series();
      final ctx = await TestContext.onPageOf(tester, series.episode('e11'), {
        ...series.answers,
        'POST /UserPlayedItems/e11': (ApiRequest _) {
          series._watched.add('e11');
          return const <String, Object?>{};
        },
        'DELETE /UserPlayedItems/e11': const <String, Object?>{},
      });

      await ctx.press([right, select]);
      expect(find.text('Play S1 E2'), findsOneWidget);
      await ctx.press([select]);

      expect(ctx.server.changes.last, 'DELETE /UserPlayedItems/e11');
      await ctx.finish();
    });

    testWidgets('moves its row of episodes on, also into the next season', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _Series().episode('e12'), _Series().answers);
      await ctx.press([down, down, right, LogicalKeyboardKey.mediaPlayPause]);
      expect(started(ctx), 'e13');
      await watchToEnd(ctx);
      await ctx.back();

      await ctx.press([down, down]);

      expect(highlightedCard(tester), 'e21');
      await ctx.finish();
    });

    testWidgets('stays as it is when the music behind it ends', (tester) async {
      final ctx = await TestContext.onPageOf(tester, _Series().episode('e11'), {
        ..._Series().answers,
        'POST /Items/s1/PlaybackInfo': {'MediaSources': newSong(1)['MediaSources']},
      });
      await ctx.press([select]);
      await watchToEnd(ctx);
      await ctx.press([select]);
      await watchToEnd(ctx);
      await ctx.back();
      await ctx.play(newSong(1));
      await ctx.back();
      await ctx.press([down, down, left]);
      expect(highlightedCard(tester), 'e12');

      await watchToEnd(ctx);

      expect(ctx.session.player.isIdle, isTrue);
      expect(highlightedCard(tester), 'e12');
      await ctx.press([up, up]);
      expect(ctx.isHighlighted('Play S1 E3'), isTrue);
      await ctx.finish();
    });
  });

  group('the page of a season', () {
    Future<TestContext> open(WidgetTester tester, _Series series) =>
        TestContext.onPageOf(tester, _Series._season(1), series.answers);

    testWidgets('stands on the next episode after playing', (tester) async {
      final ctx = await open(tester, _Series());

      await ctx.press([select]);
      await ctx.press([select]);
      await watchToEnd(ctx);
      await ctx.back();
      await ctx.back();

      expect(find.byType(SeasonScreen), findsOneWidget);
      expect(highlightedRow(tester), 1);
      await ctx.finish();
    });

    testWidgets('stays on the last one when the season is over', (tester) async {
      final ctx = await open(tester, _Series().._watched.addAll(['e11', 'e12']));
      expect(highlightedRow(tester), 2);

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
      await watchToEnd(ctx);
      await ctx.back();

      expect(highlightedRow(tester), 2);
      await ctx.finish();
    });

    testWidgets('stays where it is when something is marked by hand', (tester) async {
      final series = _Series();
      final ctx = await open(tester, series);
      await ctx.press([down]);

      series._watched.addAll(['e11', 'e12']);
      ctx.session.library.markChanged();
      await ctx.settle();

      expect(highlightedRow(tester), 1);
      await ctx.finish();
    });
  });

  testWidgets('a row on the home screen goes from an episode to the next one', (tester) async {
    final series = _Series();
    final ctx = TestContext(tester, {
      ...series.answers,
      // Whatever was watched last comes first.
      'GET /Shows/NextUp': (ApiRequest _) => newPage(
        series._watched.isEmpty ? [newFilm(7), series.episode('e11')] : [series.episode('e12'), newFilm(7), newFilm(8)],
      ),
    });
    await ctx.start();
    await ctx.press([down, right, LogicalKeyboardKey.mediaPlayPause]);
    expect(started(ctx), 'e11');

    await watch(ctx, const Duration(minutes: 19));
    await ctx.press([LogicalKeyboardKey.mediaStop]);

    expect(highlightedCard(tester), 'e12');
    await ctx.finish();
  });
}
