import 'package:client/components/button_tiles.dart';
import 'package:client/components/play_picture.dart';
import 'package:client/components/sheet.dart';
import 'package:client/screens/details/episode_row.dart';
import 'package:client/screens/details/season_episodes.dart';
import 'package:client/screens/details/season_screen.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _episodesPath = 'GET /Shows/series/Episodes';
const _series = <String, Object?>{'Id': 'series', 'Name': 'Harbour', 'Type': 'Series'};
const _seen = {
  'UserData': {'Played': true},
};

Map<String, Object?> _newSeason(int number) => {
  'Id': 'season$number',
  'Name': 'Season $number',
  'Type': 'Season',
  'SeriesId': 'series',
  'SeriesName': 'Harbour',
  'IndexNumber': number,
};

Map<String, Object?> _newEpisode(int season, int number, {Map<String, Object?> extra = const {}}) => {
  ...newFilm(season * 1000 + number),
  'Id': 'e$season-$number',
  'Name': 'Chapter $season.$number',
  'Type': 'Episode',
  'SeriesId': 'series',
  'SeriesName': 'Harbour',
  'SeasonId': 'season$season',
  'ParentIndexNumber': season,
  'IndexNumber': number,
  ...extra,
};

/// Without one the first episode of all is asked for.
int _seasonOf(ApiRequest request) => int.parse((request.uri.queryParameters['seasonId'] ?? 'season1').substring(6));

/// Opens a series on a phone, where the episode [next] of the season [on] is next.
Future<TestContext> _open(
  WidgetTester tester, {
  int seasons = 3,
  int episodes = 3,
  int on = 1,
  int? next = 1,
  Map<String, Object?> extra = const {},
  Map<String, Object?> answers = const {},
}) async {
  Map<String, Object?> episode(int season, int number) => _newEpisode(
    season,
    number,
    extra: season < on || season == on && (next == null || number < next) ? _seen : (number == next ? extra : const {}),
  );
  final ctx = TestContext(tester, {
    'GET /Items/series': _series,
    'GET /Shows/NextUp': newPage([if (next != null) episode(on, next)]),
    'GET /Shows/series/Seasons': newPage([for (var i = 1; i <= seasons; i++) _newSeason(i)]),
    _episodesPath: (ApiRequest request) =>
        newPage([for (var i = 1; i <= episodes; i++) episode(_seasonOf(request), i)]),
    for (var i = 1; i <= episodes; i++) ...{
      'GET /Items/e$on-$i': episode(on, i),
      'POST /Items/e$on-$i/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': episode(on, i)['MediaSources']},
    },
    for (var i = 1; i <= seasons; i++) 'GET /Items/season$i': _newSeason(i),
    ...answers,
  });
  await ctx.start(phone: _phone, edges: const EdgeInsets.only(top: 47, bottom: 34));
  ctx.services.hands!.useFinger();
  openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(_series));
  await ctx.settle();
  return ctx;
}

Future<void> _tap(TestContext ctx, Finder what) async {
  await ctx.fingers.tap(ctx.tester.getCenter(what));
  await ctx.settle();
}

Future<void> _goDown(TestContext ctx, [double distance = 350]) async {
  await ctx.fingers.pull(const Offset(20, 700), Offset(20, 700 - distance));
  await ctx.settle();
}

/// The numbers of the episodes that are built, in their order.
List<int?> _numbers(WidgetTester tester) => [
  for (final row in tester.widgetList<EpisodeRow>(find.byType(EpisodeRow))) row.episode.indexNumber,
];

Finder _rowOf(String name) => find.ancestor(of: find.textContaining(name), matching: find.byType(EpisodeRow));

void main() {
  testWidgets('a screen reader hears which episodes were watched, and that their pictures play', (tester) async {
    final semantics = tester.ensureSemantics();
    final ctx = await _open(tester, next: 2);

    final pictures = [
      for (final picture in find.byType(PlayPicture).evaluate()) tester.getSemantics(find.byWidget(picture.widget)),
    ];
    expect(pictures.map((picture) => picture.label).take(2), ['Play 1. Chapter 1.1\nWatched', 'Play 2. Chapter 1.2']);
    expect(pictures.first, isSemantics(isButton: true, hasTapAction: true));
    semantics.dispose();
    await ctx.finish();
  });

  testWidgets('shows how far each episode is watched, the one that goes on first', (tester) async {
    final ctx = await _open(
      tester,
      next: 2,
      extra: {
        'Overview': 'A boat comes in.',
        'UserData': {'PlaybackPositionTicks': const Duration(minutes: 66).inTicks},
      },
    );

    // Its name does not come apart at the end of a line.
    expect(
      find.descendant(
        of: find.byType(BroadButton),
        matching: find.textContaining(RegExp(r'Resume\sS1\sE2.+24\smin\sleft')),
      ),
      findsOneWidget,
    );
    expect(find.descendant(of: _rowOf('1. Chapter 1.1'), matching: find.text('1h 30m')), findsOneWidget);
    expect(find.descendant(of: _rowOf('2. Chapter 1.2'), matching: find.text('24 min left')), findsOneWidget);
    expect(find.text('A boat comes in.'), findsOneWidget);
    expect(find.byType(SeasonEpisodes), findsNothing);
    expectTargets(tester);
    await ctx.finish();
  });

  testWidgets('plays an episode from its picture, and opens it from its name', (tester) async {
    final ctx = await _open(tester);
    await _goDown(ctx);
    final row = _rowOf('2. Chapter 1.2');

    await _tap(ctx, find.text('2. Chapter 1.2'));
    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen).last).itemId, 'e1-2');
    expect(find.byType(PlayerScreen), findsNothing);
    await ctx.back();
    await _tap(ctx, find.descendant(of: row, matching: find.byType(PlayPicture)));

    expect(find.byType(PlayerScreen), findsOneWidget);
    expect((ctx.server.to('/Sessions/Playing').single.body! as Map<String, Object?>)['ItemId'], 'e1-2');
    await ctx.finish();
  });

  testWidgets('opens the sheet of an episode that is held', (tester) async {
    final ctx = await _open(tester);
    await _goDown(ctx);

    await ctx.fingers.hold(tester.getCenter(find.text('2. Chapter 1.2')));
    await ctx.settle();

    final sheet = find.byType(SheetPage);
    expect(find.descendant(of: sheet, matching: find.textContaining('Chapter 1.2')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Go to the series')), findsNothing);
    await ctx.finish();
  });

  testWidgets('shows another season in the same page, and opens that only when it is on show', (tester) async {
    final ctx = await _open(tester);

    await _tap(ctx, find.text('Season 2'));
    expect(find.byType(SeasonScreen), findsNothing);
    expect(_numbers(tester), [1, 2, 3]);
    expect(find.text('1. Chapter 2.1'), findsOneWidget);

    // What was there before is there at once.
    ctx.server.answers[_episodesPath] = const ServerUnreachable('');
    await ctx.fingers.tap(tester.getCenter(find.text('Season 1')));
    await tester.pump();
    expect(find.text('1. Chapter 1.1'), findsOneWidget);
    await ctx.settle();
    expect(find.text('1. Chapter 1.1'), findsOneWidget);

    await _tap(ctx, find.text('Season 1'));
    expect(find.byType(SeasonScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('loads them again when a finger pulls the page down', (tester) async {
    final ctx = await _open(tester);
    final asked = ctx.server.to('/Shows/series/Episodes').length;
    ctx.server.answers[_episodesPath] = newPage([for (var i = 1; i <= 4; i++) _newEpisode(1, i)]);

    await ctx.fingers.pull(const Offset(200, 100), const Offset(200, 320));
    await ctx.settle();

    expect(ctx.server.to('/Shows/series/Episodes'), hasLength(asked + 1));
    expect(_numbers(tester), [1, 2, 3, 4]);
    await ctx.finish();
  });

  testWidgets('has the cast and what is like it after the episodes', (tester) async {
    final ctx = await _open(
      tester,
      answers: {
        'GET /Items/series': {
          ..._series,
          'People': [
            {'Id': 'p1', 'Name': 'Ada Moor', 'Type': 'Actor'},
          ],
        },
        'GET /Items/series/Similar': newPage([newFilm(5)]),
      },
    );
    await _goDown(ctx);

    final cast = tester.getRect(find.text('Cast and crew')).top;
    expect(cast, greaterThan(tester.getRect(_rowOf('3. Chapter 1.3')).bottom));
    expect(tester.getRect(find.text('More like this')).top, greaterThan(cast));
    await ctx.finish();
  });

  group('of a long season', () {
    testWidgets('begins right before the one that is next, and shows the others when asked', (tester) async {
      final ctx = await _open(tester, episodes: 12, next: 8);
      expect(find.text('6 earlier episodes'), findsOneWidget);
      expect(_numbers(tester).first, 7);
      final place = tester.getTopLeft(find.text('6 earlier episodes')).dy;

      await _tap(ctx, find.text('6 earlier episodes'));

      expect(find.text('6 earlier episodes'), findsNothing);
      expect(_numbers(tester).first, 1);
      expect(tester.getTopLeft(_rowOf('1. Chapter 1.1')).dy, moreOrLessEquals(place, epsilon: 30));
      await ctx.finish();
    });

    testWidgets('leaves out no more than is worth it', (tester) async {
      final ctx = await _open(tester, episodes: 12, next: 4);

      expect(find.textContaining('earlier'), findsNothing);
      expect(_numbers(tester).first, 1);
      await ctx.finish();
    });

    testWidgets('does not put what comes after them out of reach', (tester) async {
      final ctx = await _open(tester, episodes: 100, next: 40);
      for (var i = 0; i < 4 && find.textContaining('more episodes').hitTestable().evaluate().isEmpty; i++) {
        await _goDown(ctx, 650);
      }

      final place = tester.getTopLeft(find.text('38 more episodes')).dy;
      await _tap(ctx, find.text('38 more episodes'));

      expect(find.text('38 more episodes'), findsNothing);
      expect(tester.getTopLeft(_rowOf('63. Chapter 1.63')).dy, moreOrLessEquals(place, epsilon: 30));
      await ctx.finish();
    });

    testWidgets('goes on in its place after an episode was played there', (tester) async {
      final ctx = await _open(tester, episodes: 12, next: 8);
      ctx.session.player.lastPlayed.value = LastPlayed(
        item: BaseItemDto(_newEpisode(1, 8)),
        upNext: BaseItemDto(_newEpisode(1, 9)),
      );
      await ctx.settle();

      expect(find.text('6 earlier episodes'), findsOneWidget);
      expect(_numbers(tester).first, 7);
      await ctx.finish();
    });
  });

  testWidgets('has the open one of many seasons in sight', (tester) async {
    final ctx = await _open(tester, seasons: 40, on: 31, next: 2);

    final tab = tester.getRect(find.text('Season 31'));
    expect(tab.left, greaterThanOrEqualTo(0));
    expect(tab.right, lessThanOrEqualTo(_phone.width));
    expect(find.text('2. Chapter 31.2'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('begins with the first season when all is watched', (tester) async {
    final ctx = await _open(tester, seasons: 2, on: 2, next: null);

    expect(_numbers(tester), [1, 2, 3]);
    expect(find.text('1. Chapter 1.1'), findsOneWidget);
    expect(find.textContaining('Resume'), findsNothing);
    await ctx.finish();
  });

  testWidgets('says when an episode comes out, and does not play it', (tester) async {
    final unaired = _newEpisode(
      1,
      2,
      extra: {'LocationType': 'Virtual', 'PremiereDate': '2099-03-05T00:00:00Z', 'MediaSources': null},
    );
    final ctx = await _open(
      tester,
      answers: {
        _episodesPath: newPage([_newEpisode(1, 1), unaired]),
      },
    );

    final row = _rowOf('2. Chapter 1.2');
    expect(find.descendant(of: row, matching: find.textContaining('5 March 2099')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.byType(PlayPicture)), findsNothing);
    await ctx.finish();
  });

  testWidgets('says that a season is empty', (tester) async {
    final ctx = await _open(tester, answers: {_episodesPath: newPage(const [])});

    expect(find.text('Nothing here yet'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('offers to try again when the episodes do not come, with the rest of the page in its place', (
    tester,
  ) async {
    final ctx = await _open(tester, answers: {_episodesPath: const RequestRejected(500, '')});
    expect(find.textContaining(RegExp(r'Play\sS1\sE1')), findsOneWidget);
    await _goDown(ctx, 100);

    ctx.server.answers[_episodesPath] = newPage([_newEpisode(1, 1)]);
    await _tap(ctx, find.text('Try again'));

    expect(find.text('1. Chapter 1.1'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('has a row of them beside each other on a tablet, whose seasons are tabs for a finger', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items/series': _series,
      'GET /Shows/NextUp': newPage([_newEpisode(1, 1)]),
      'GET /Shows/series/Seasons': newPage([_newSeason(1), _newSeason(2)]),
      _episodesPath: (ApiRequest request) => newPage([_newEpisode(_seasonOf(request), 1)]),
    });
    await ctx.start(phone: const Size(820, 1180));
    ctx.services.hands!.useFinger();
    openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(_series));
    await ctx.settle();
    expect(find.byType(SeasonEpisodes), findsOneWidget);

    await _tap(ctx, find.text('Season 2'));

    expect(find.byType(SeasonScreen), findsNothing);
    expect(find.text('Chapter 2.1'), findsWidgets);
    await ctx.finish();
  });

  testWidgets('is all within reach of the keys in a narrow window', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items/series': _series,
      'GET /Shows/NextUp': newPage([_newEpisode(1, 2)]),
      'GET /Shows/series/Seasons': newPage([_newSeason(1), _newSeason(2)]),
      _episodesPath: (ApiRequest request) => newPage([for (var i = 1; i <= 3; i++) _newEpisode(_seasonOf(request), i)]),
      'GET /Items/e2-2': _newEpisode(2, 2),
    });
    await ctx.start(window: const Size(480, 700));
    openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(_series));
    await ctx.settle();

    bool isOn(String name) => tester.widget<EpisodeRow>(_rowOf(name)).isFocused;
    // The buttons are in two lines, and below them are the seasons.
    await ctx.press([down, down, right, down]);
    expect(isOn('1. Chapter 2.1'), isTrue);
    await ctx.press([down, select]);

    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen).last).itemId, 'e2-2');
    await ctx.finish();
  });
}
