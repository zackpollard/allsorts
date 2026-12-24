import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/components/item_card.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/details/season_episodes.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/scope.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _series = <String, Object?>{'Id': 'series', 'Name': 'Harbour', 'Type': 'Series'};

/// On a phone the episodes are below each other, see `series_rows_test.dart`.
const _tablet = Size(820, 1180);
const _seasonsPath = 'GET /Shows/series/Seasons';

Map<String, Object?> _newSeason(int number, {String? id}) => {
  'Id': id ?? 'season$number',
  'Name': 'Season $number',
  'Type': 'Season',
  'SeriesId': 'series',
  'SeriesName': 'Harbour',
  'IndexNumber': number,
};

Map<String, Object?> _newEpisode(int season, int number, {Map<String, Object?> extra = const {}}) => {
  ...newFilm(season * 10 + number),
  'Id': 'e$season$number',
  'Name': 'Chapter $season.$number',
  'Type': 'Episode',
  'SeriesId': 'series',
  'SeriesName': 'Harbour',
  'SeasonId': 'season$season',
  'ParentIndexNumber': season,
  'IndexNumber': number,
  ...extra,
};

/// Three seasons, with the second episode of the second one next.
final _answers = <String, Object?>{
  'GET /Items/series': _series,
  'GET /Shows/NextUp': newPage([_newEpisode(2, 2)]),
  _seasonsPath: newPage([_newSeason(1), _newSeason(2), _newSeason(3)]),
  'GET /Shows/series/Episodes': (ApiRequest request) {
    final season = int.parse(request.uri.queryParameters['seasonId']!.substring(6, 7));
    return newPage([for (var number = 1; number <= 3; number++) _newEpisode(season, number)]);
  },
};

/// Opens the page of what a card shows, and gives the server the time it needs for everything that is not held.
Future<TestContext> _open(
  WidgetTester tester,
  Map<String, Object?> card, [
  Map<String, Object?> answers = const {},
  Size? phone,
]) async {
  final ctx = TestContext(tester, {..._answers, ...answers});
  await ctx.start(phone: phone);
  openItem(tester.element(find.byType(HomeShell)), BaseItemDto(card));
  await ctx.settle();
  return ctx;
}

double _topOfEpisodes(WidgetTester tester) => tester.getTopLeft(find.byType(SeasonEpisodes)).dy;

/// What the row of seasons has marked as open.
List<String> _openSeasons(WidgetTester tester) => [
  for (final row in tester.widgetList<ButtonRow>(find.byType(ButtonRow)))
    if (row.isQuiet)
      for (final action in row.actions)
        if (action.isOn) action.label,
];

List<String> _cards(WidgetTester tester) => [
  for (final card in tester.widgetList<ItemCard>(
    find.descendant(of: find.byType(SeasonEpisodes), matching: find.byType(ItemCard)),
  ))
    card.item.id!,
];

/// The one with the highlight, if it is in sight.
String? _highlighted(WidgetTester tester) => find
    .byType(ItemCard)
    .hitTestable()
    .evaluate()
    .map((card) => card.widget as ItemCard)
    .where((card) => card.isFocused)
    .firstOrNull
    ?.item
    .id;

/// Seasons with more episodes than fit on the screen.
Object? _manyEpisodes(ApiRequest request) {
  final season = int.parse(request.uri.queryParameters['seasonId']!.substring(6, 7));
  return newPage([for (var number = 1; number <= 20; number++) _newEpisode(season, number)]);
}

void main() {
  testWidgets('shows seasons and episodes without waiting for titles like it, and nothing moves when those come', (
    tester,
  ) async {
    final similar = Completer<Object?>();
    final ctx = await _open(tester, _series, {'GET /Items/series/Similar': similar});
    expect(_openSeasons(tester), ['Season 2']);
    expect(_cards(tester), containsAll(['e21', 'e22', 'e23']));
    final top = _topOfEpisodes(tester);

    similar.complete(newPage([newFilm(5)]));
    await ctx.settle();

    expect(_topOfEpisodes(tester), top);
    expect(ctx.isHighlighted('Play S2 E2'), isTrue);
    await ctx.press([down, down, down]);
    expect(find.text('More like this'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('shows the episodes before the seasons, and stays with them when those come', (tester) async {
    final seasons = Completer<Object?>();
    final ctx = await _open(tester, _series, {_seasonsPath: seasons});
    final top = _topOfEpisodes(tester);
    // There is nothing yet to stop at on the way.
    await ctx.press([down, right]);
    expect(tester.widgetList<ItemCard>(find.byType(ItemCard)).where((card) => card.isFocused).single.item.id, 'e23');
    await ctx.press([up]);
    expect(ctx.isHighlighted('Play S2 E2'), isTrue);
    await ctx.press([down]);

    seasons.complete(_answers[_seasonsPath]);
    await ctx.settle();

    expect(tester.widgetList<ItemCard>(find.byType(ItemCard)).where((card) => card.isFocused).single.item.id, 'e23');
    expect(_openSeasons(tester), ['Season 2']);
    await ctx.press([up]);
    expect(ctx.isHighlighted('Season 2'), isTrue);
    await ctx.press([up]);
    expect(_topOfEpisodes(tester), top);
    expect(ctx.server.to('/Shows/series/Episodes'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('starts late in a season at the episode to watch', (tester) async {
    final ctx = await _open(tester, _series, {
      'GET /Shows/NextUp': newPage([_newEpisode(2, 11)]),
      'GET /Shows/series/Episodes': _manyEpisodes,
    });

    await ctx.press([down, down]);

    expect(_highlighted(tester), 'e211');
    await ctx.finish();
  });

  group('the row of episodes keeps its place', () {
    Future<TestContext> goTo14(WidgetTester tester, Map<String, Object?> series) async {
      final ctx = await _open(tester, series, {
        'GET /Items/series': series,
        'GET /Shows/series/Episodes': _manyEpisodes,
        'GET /Items/series/SpecialFeatures': [newFilm(1)],
      });
      await ctx.press([down, down, for (var i = 0; i < 12; i++) right]);
      expect(_highlighted(tester), 'e214');
      return ctx;
    }

    testWidgets('once it has scrolled away', (tester) async {
      final ctx = await goTo14(tester, {
        ..._series,
        'SpecialFeatureCount': 1,
        'People': [
          for (final kind in ['Actor', 'GuestStar']) {'Id': kind, 'Name': kind, 'Type': kind},
        ],
      });

      await ctx.press([down, down, down]);
      expect(find.byType(SeasonEpisodes, skipOffstage: false), findsNothing);
      await ctx.press([up, up, up]);

      expect(_highlighted(tester), 'e214');
      await ctx.finish();
    });

    testWidgets('while another season was open', (tester) async {
      final ctx = await goTo14(tester, _series);

      await ctx.press([up, right]);
      await ctx.settle(backdropDelay);
      expect(_cards(tester), contains('e31'));
      await ctx.press([left, down]);

      expect(_highlighted(tester), 'e214');
      await ctx.finish();
    });
  });

  testWidgets('takes the way to other people along as it scrolls, and brings it back', (tester) async {
    final ctx = await _open(tester, _series, {
      'GET /Items/series': {
        ..._series,
        'People': [
          for (var i = 0; i < 4; i++) {'Id': 'p$i', 'Name': 'Person $i', 'Type': 'Actor'},
        ],
      },
    });
    double seen() => tester.widget<AnimatedOpacity>(find.byKey(const ValueKey('corner'))).opacity;
    expect(seen(), 1);

    await ctx.press([down, down, down]);
    expect(seen(), 0);

    await ctx.press([up, up, up]);
    expect(seen(), 1);
    await ctx.finish();
  });

  testWidgets('of an episode shows the others of its season before the seasons', (tester) async {
    final ctx = await _open(tester, _newEpisode(3, 1), {
      'GET /Items/e31': _newEpisode(3, 1),
      _seasonsPath: Completer<Object?>(),
    });

    expect(_cards(tester), contains('e32'));
    await ctx.finish();
  });

  for (final (name, id, open) in [
    ('the season is listed under another id', 'other2', ['Season 2']),
    ('the season is not listed at all', null, <String>[]),
  ]) {
    testWidgets('stays with the season of the next episode when $name', (tester) async {
      final seasons = Completer<Object?>();
      final ctx = await _open(tester, _series, {_seasonsPath: seasons});
      expect(_cards(tester), contains('e22'));

      seasons.complete(newPage([_newSeason(1), if (id != null) _newSeason(2, id: id), _newSeason(3)]));
      await ctx.settle();

      expect(_cards(tester), contains('e22'));
      expect(_openSeasons(tester), open);
      expect(ctx.server.to('/Shows/series/Episodes'), hasLength(1));
      await ctx.press([down, right]);
      expect(_cards(tester), isNot(contains('e22')));
      await ctx.finish();
    });
  }

  testWidgets('waits for the seasons with an episode that is not there, whose own season may be left out', (
    tester,
  ) async {
    final unaired = _newEpisode(4, 1, extra: {'LocationType': 'Virtual', 'MediaSources': null});
    final seasons = Completer<Object?>();
    final ctx = await _open(tester, unaired, {'GET /Items/e41': unaired, _seasonsPath: seasons});
    expect(find.byType(SeasonEpisodes), findsNothing);

    seasons.complete(_answers[_seasonsPath]);
    await ctx.settle();

    expect(_openSeasons(tester), ['Season 1']);
    expect(_cards(tester), contains('e11'));
    await ctx.finish();
  });

  testWidgets('keeps the seasons of the latest question', (tester) async {
    final first = Completer<Object?>();
    final ctx = await _open(tester, _series, {_seasonsPath: first});
    ctx.server.answers[_seasonsPath] = newPage([_newSeason(2), _newSeason(3)]);
    SessionScope.of(tester.element(find.byType(DetailsScreen))).library.markChanged();
    await ctx.settle();
    expect(find.text('Season 3'), findsOneWidget);

    first.complete(_answers[_seasonsPath]);
    await ctx.settle();

    expect(find.text('Season 1'), findsNothing);
    await ctx.finish();
  });

  testWidgets('keeps the seasons that came while the rest did not, when they fail the next time', (tester) async {
    final ctx = await _open(tester, _series, {'GET /Items/series/Similar': Completer<Object?>()});
    ctx.server.answers[_seasonsPath] = 500;

    SessionScope.of(tester.element(find.byType(DetailsScreen))).library.markChanged();
    await ctx.settle();

    expect(find.text('Season 3'), findsOneWidget);
    await ctx.finish();
  });

  for (final (name, answer) in [('fails', 500), ('finds nothing', newPage(const []))]) {
    testWidgets('is there without a button to play when the question for the next episode $name', (tester) async {
      final ctx = await _open(tester, _series, {
        'GET /Shows/NextUp': answer,
        if (answer != 500) 'GET /Shows/series/Episodes': answer,
      });

      expect(find.textContaining('Play'), findsNothing);
      expect(ctx.isHighlighted('Shuffle'), isTrue);
      expect(_openSeasons(tester), ['Season 1']);
      await ctx.finish();
    });
  }

  for (final (name, card, shown) in [('a series', _series, 'Play S2 E2'), ('a season', _newSeason(2), 'Chapter 2.3')]) {
    testWidgets('of $name says that the server is away, and comes by itself once it is back', (tester) async {
      final path = 'GET /Items/${card['Id']}';
      final ctx = await _open(tester, card, {path: const ServerUnreachable('')});
      expect(find.text("Can't reach your server"), findsOneWidget);
      expect(ctx.isHighlighted('Try again'), isTrue);

      ctx.server.answers[path] = card;
      await tester.pump(retryDelay);
      await ctx.settle();

      expect(find.text('Try again'), findsNothing);
      expect(find.textContaining(shown), findsOneWidget);
      await ctx.finish();
    });
  }

  testWidgets('of a season comes in one trip, also from the menu of an episode', (tester) async {
    final season = Completer<Object?>();
    final ctx = TestContext(tester, {
      ..._answers,
      'GET /Items/Latest': [_newEpisode(2, 1)],
      'GET /Items/e21': _newEpisode(2, 1),
      'GET /Items/season2': season,
    });
    await ctx.start();
    await ctx.press([down]);
    await ctx.hold(select);
    await ctx.choose('Go to the season');
    expect(ctx.server.to('/Shows/series/Episodes'), hasLength(1));

    season.complete(_newSeason(2));
    await ctx.settle();

    expect(find.textContaining('Chapter 2.3'), findsOneWidget);
    await ctx.finish();
  });

  group('a finger that pulls the page down', () {
    Future<void> pull(TestContext ctx) => ctx.fingers.pull(const Offset(200, 400), const Offset(200, 620));

    /// The seasons whose episodes were asked for since [before].
    List<String?> askedSince(TestContext ctx, int before) => [
      for (final request in ctx.server.to('/Shows/series/Episodes').skip(before))
        request.uri.queryParameters['seasonId'],
    ];

    testWidgets('loads the episodes in it again', (tester) async {
      var count = 2;
      final ctx = await _open(tester, _series, {
        'GET /Shows/series/Episodes': (ApiRequest _) =>
            newPage([for (var number = 1; number <= count; number++) _newEpisode(2, number)]),
      }, _tablet);
      expect(_cards(tester), ['e21', 'e22']);
      final before = askedSince(ctx, 0).length;

      count = 3;
      await pull(ctx);
      await ctx.settle();

      expect(askedSince(ctx, before), ['season2']);
      expect(_cards(tester), ['e21', 'e22', 'e23']);
      await ctx.finish();
    });

    testWidgets('hears when those did not come, and they stay', (tester) async {
      final ctx = await _open(tester, _series, const {}, _tablet);

      ctx.server.answers['GET /Shows/series/Episodes'] = 500;
      await pull(ctx);
      await tester.pump(const Duration(milliseconds: 500));

      expect(ctx.services.toasts.shown.value.single.text, t('error_unexpected'));
      expect(_cards(tester), contains('e22'));
      await ctx.settle();
      await ctx.finish();
    });

    testWidgets('loads only those of the season that is there now', (tester) async {
      final ctx = await _open(tester, _series, const {}, _tablet);
      await ctx.press([down]);
      await ctx.press([right]);
      await ctx.settle(backdropDelay);
      expect(_openSeasons(tester), ['Season 3']);
      await ctx.press([up, up]);
      final before = askedSince(ctx, 0).length;

      await pull(ctx);
      await ctx.settle();

      expect(askedSince(ctx, before), ['season3']);
      await ctx.finish();
    });
  });
}
