import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted, titles;

void main() {
  /// Opens the only library, with the remote on what it shows first.
  Future<TestContext> open(WidgetTester tester, [Map<String, Object?> answers = const {}]) async {
    final ctx = TestContext(tester, answers);
    await ctx.start();
    await ctx.press([up, right, select]);
    return ctx;
  }

  /// From the list to the tabs above it.
  const toTabs = [up, up];

  testWidgets('starts on the tab chosen for it', (tester) async {
    final ctx = await open(tester, {
      'GET /DisplayPreferences/usersettings': {
        'CustomPrefs': {'landing-films': 'studios'},
      },
      'GET /Studios': newPage([
        {'Id': 's1', 'Name': 'Amber Pictures', 'Type': 'Studio'},
      ]),
    });

    expect(highlighted(tester), 'Amber Pictures');
    expect(ctx.server.to('/Studios').single.uri.queryParameters['includeItemTypes'], 'Movie');
    await ctx.finish();
  });

  testWidgets('down from the navigation stops at the tabs, OK goes past them', (tester) async {
    final ctx = await open(tester, {
      'GET /DisplayPreferences/usersettings': {
        'CustomPrefs': {'landing-films': 'studios'},
      },
      'GET /Studios': newPage([
        {'Id': 's1', 'Name': 'Amber Pictures', 'Type': 'Studio'},
      ]),
    });

    await ctx.press([...toTabs, up, down]);
    expect(highlighted(tester), isNull);
    await ctx.press([down]);
    expect(highlighted(tester), 'Amber Pictures');
    await ctx.press([...toTabs, up, select]);
    expect(highlighted(tester), 'Amber Pictures');
    await ctx.finish();
  });

  testWidgets('a studio opens as the list of what it made', (tester) async {
    final ctx = await open(tester, {
      'GET /DisplayPreferences/usersettings': {
        'CustomPrefs': {'landing-films': 'studios'},
      },
      'GET /Studios': newPage([
        {'Id': 's1', 'Name': 'Amber Pictures', 'Type': 'Studio'},
      ]),
    });

    await ctx.press([select]);

    expect(find.text('Amber Pictures'), findsOneWidget);
    expect(ctx.server.to('/Items').last.uri.queryParameters['studioIds'], 's1');
    await ctx.finish();
  });

  group('genres', () {
    final genres = {
      'GET /Genres': newPage([
        for (var i = 0; i < 30; i++) {'Id': 'g$i', 'Name': 'Genre $i', 'Type': 'Genre'},
      ]),
    };

    testWidgets('say why they are empty when loading them fails, and OK tries again', (tester) async {
      final ctx = await open(tester, genres);
      ctx.server.answers['GET /Items'] = 500;
      await ctx.press([...toTabs, right, right, right, right, down]);
      ShelfTitle first() => tester.widgetList<ShelfTitle>(find.byType(ShelfTitle)).first;
      expect(first().note, 'Something went wrong');

      ctx.server.answers['GET /Items'] = newPage([newFilm(1)]);
      await ctx.press([select]);

      expect(first().note, isNull);
      await ctx.press([right]);
      expect(highlighted(tester), 'Film 1');
      await ctx.finish();
    });

    testWidgets('load as they come into view', (tester) async {
      final ctx = await open(tester, genres);

      await ctx.press([...toTabs, right, right, right, right, down]);

      expect(titles(tester).first, 'Genre 0');
      final before = ctx.server.requests.where((request) => request.uri.queryParameters.containsKey('genreIds'));
      expect(before.length, lessThan(8));
      await ctx.press([for (var i = 0; i < 12; i++) down]);
      expect(ctx.server.requests.map((request) => request.uri.queryParameters['genreIds']), contains('g12'));
      expect(
        tester.widgetList<ShelfTitle>(find.byType(ShelfTitle)).singleWhere((row) => row.isActive).title,
        'Genre 12',
      );
      await ctx.finish();
    });

    testWidgets('open as a whole from the first card', (tester) async {
      final ctx = await open(tester, genres);
      await ctx.press([...toTabs, right, right, right, right, down]);

      await ctx.press([select]);

      expect(find.text('Genre 0'), findsOneWidget);
      expect(find.text('100 items'), findsOneWidget);
      final query = ctx.server.to('/Items').last.uri.queryParameters;
      expect((query['genreIds'], query['parentId'], query['includeItemTypes']), ('g0', 'films', 'Movie'));
      await ctx.back();
      await ctx.press([right]);
      expect(highlighted(tester), 'Film 0');
      await ctx.finish();
    });

    testWidgets('hold their menu on that card, which puts them on the home screen', (tester) async {
      final ctx = await open(tester, {
        ...genres,
        'GET /Items/g0': {'Id': 'g0', 'Name': 'Genre 0', 'Type': 'Genre'},
      });
      await ctx.press([...toTabs, right, right, right, right, down, left]);

      await ctx.hold(select);
      expect(ctx.choices, contains('Show on the home screen'));
      await ctx.choose('Show on the home screen');

      expect(ctx.session.home.rows.has(const BaseItemDto({'Id': 'g0'})), isTrue);
      await ctx.finish();
    });

    testWidgets('say when there are none, and keep the remote', (tester) async {
      final ctx = await open(tester, {'GET /Genres': newPage(const [])});

      Color? shade() => tester.widget<Text>(find.text('Nothing here yet')).style?.color;

      await ctx.press([...toTabs, right, right, right, right]);
      await ctx.settle();
      expect(shade(), Palette.textMuted);
      await ctx.press([down]);
      expect(shade(), Palette.text);
      await ctx.press([up, left, left, left, left, down]);
      expect(highlighted(tester), 'Film 0');
      await ctx.finish();
    });
  });

  group('a tab that is still loading', () {
    const toGenres = [...toTabs, right, right, right, right, down];
    final genres = newPage([
      {'Id': 'g1', 'Name': 'Comedy', 'Type': 'Genre'},
    ]);

    /// Whether the remote is in the row of the only genre.
    bool isInRow(WidgetTester tester) => tester.widget<ShelfTitle>(find.byType(ShelfTitle)).isActive;

    testWidgets('holds the remote until its rows are there', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await open(tester, {'GET /Genres': answer});
      await ctx.press(toGenres);

      answer.complete(genres);
      await ctx.settle();

      expect(isInRow(tester), isTrue);
      await ctx.finish();
    });

    testWidgets('leaves the remote alone once it went back up', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await open(tester, {'GET /Genres': answer});
      await ctx.press([...toGenres, up]);

      answer.complete(genres);
      await ctx.settle();

      expect(isInRow(tester), isFalse);
      await ctx.press([down]);
      expect(isInRow(tester), isTrue);
      await ctx.finish();
    });

    testWidgets('keeps the remote while it tries again', (tester) async {
      final ctx = await open(tester, {'GET /Genres': 500});
      await ctx.press(toGenres);
      expect(ctx.isHighlighted('Try again'), isTrue);

      final answer = ctx.server.answers['GET /Genres'] = Completer<Object?>();
      await ctx.press([select]);
      answer.complete(genres);
      await ctx.settle();

      expect(isInRow(tester), isTrue);
      await ctx.finish();
    });

    testWidgets('comes by itself once the server is back, with the remote in it', (tester) async {
      final ctx = await open(tester, {'GET /Genres': const ServerUnreachable('')});
      await ctx.press(toGenres);

      ctx.server.answers['GET /Genres'] = genres;
      await ctx.settle(const Duration(seconds: 6));

      expect(isInRow(tester), isTrue);
      await ctx.finish();
    });
  });

  testWidgets('a tab without favourites says how to get some', (tester) async {
    final ctx = await open(tester, {
      'GET /Items': (ApiRequest request) =>
          newPage([if (request.uri.queryParameters['filters'] != 'IsFavorite') newFilm(1)]),
    });

    await ctx.press([...toTabs, right, right, down]);

    expect(find.text('Hold OK on anything to add it to your favourites'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('playlists have square pictures', (tester) async {
    final ctx = await open(tester, {
      'GET /UserViews': newPage([
        {'Id': 'lists', 'Name': 'Playlists', 'Type': 'UserView', 'CollectionType': 'playlists'},
      ]),
      'GET /Items': newPage([
        {'Id': 'p1', 'Name': 'Rainy evening', 'Type': 'Playlist'},
      ]),
    });

    expect(tester.widget<ItemCard>(find.byType(ItemCard)).shape, CardShape.square);
    await ctx.finish();
  });

  testWidgets('upcoming episodes stand under their day', (tester) async {
    final today = tester.binding.clock.now().toUtc();
    String date(int days) => DateTime.utc(today.year, today.month, today.day + days).toIso8601String();
    Map<String, Object?> newEpisode(String name, int days) => {
      'Id': name,
      'Name': name,
      'Type': 'Episode',
      'SeriesName': 'Harbour',
      'LocationType': 'Virtual',
      'PremiereDate': date(days),
    };
    final ctx = await open(tester, {
      'GET /UserViews': newPage([
        {'Id': 'shows', 'Name': 'Series', 'Type': 'CollectionFolder', 'CollectionType': 'tvshows'},
      ]),
      'GET /Shows/Upcoming': newPage([newEpisode('One', 1), newEpisode('Two', 1), newEpisode('Three', 9)]),
    });

    await ctx.press([...toTabs, right, right, down]);

    expect(titles(tester), hasLength(2));
    expect(titles(tester).first, 'Tomorrow');
    expect(tester.widgetList<ItemCard>(find.byType(ItemCard)).map((card) => card.item.name), ['One', 'Two', 'Three']);
    await ctx.finish();
  });

  testWidgets('suggestions can be tried again when they failed', (tester) async {
    final ctx = await open(tester, {
      'GET /UserItems/Resume': const ServerUnreachable(''),
      'GET /Items/Latest': const ServerUnreachable(''),
    });
    await ctx.press([...toTabs, right, down]);
    expect(find.text("Can't reach your server"), findsOneWidget);

    ctx.server.answers['GET /Items/Latest'] = [newFilm(5)];
    await ctx.press([select]);

    expect(highlighted(tester), 'Film 5');
    await ctx.finish();
  });

  testWidgets('plays the highlighted film with the play key', (tester) async {
    final ctx = await open(tester);

    await ctx.press([right, LogicalKeyboardKey.mediaPlayPause]);

    expect(ctx.server.to('/Items/m1/PlaybackInfo'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('remembers the order of a list for the next time', (tester) async {
    final ctx = await open(tester, {'POST /DisplayPreferences/usersettings': 204});

    await ctx.press([up, select, down, select]);

    final saved = ctx.server.requests.lastWhere((request) => request.method == 'POST').body! as Map<String, Object?>;
    expect((saved['CustomPrefs']! as Map)['films-movies'], contains('DateCreated'));
    await ctx.press([down]);
    await ctx.back();
    await ctx.press([left, select]);
    await ctx.press([up, right, select]);
    expect(find.text('Sort: Recently added'), findsOneWidget);
    await ctx.finish();
  });

  group('favourites', () {
    Map<String, Object?> favorites() => {
      'GET /Items': (ApiRequest request) => newPage([
        if (request.uri.queryParameters['includeItemTypes'] == 'Movie')
          for (var i = 0; i < 20; i++) newFilm(i),
        if (request.uri.queryParameters['includeItemTypes'] == 'Series')
          {'Id': 'x', 'Name': 'Harbour', 'Type': 'Series'},
      ]),
      'GET /Persons': newPage([
        {'Id': 'p', 'Name': 'Ada Berg', 'Type': 'Person'},
      ]),
    };

    testWidgets('have a row for each kind there is, and all of a long one behind its last card', (tester) async {
      final ctx = TestContext(tester, favorites());
      await ctx.start();
      await ctx.press([up, right, right, select]);
      expect(titles(tester), ['Films', 'Series', 'People']);

      await ctx.press([for (var i = 0; i < 20; i++) right]);
      await ctx.press([select]);

      expect(ctx.server.to('/Items').last.uri.queryParameters['filters'], 'IsFavorite');
      expect(find.text('Films'), findsOneWidget);
      expect(find.text('20 items'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('say how to get some', (tester) async {
      final ctx = TestContext(tester, {'GET /Items': newPage(const [])});
      await ctx.start();

      await ctx.press([up, right, right, select]);

      expect(find.textContaining('favourites'), findsOneWidget);
      await ctx.finish();
    });
  });
}
