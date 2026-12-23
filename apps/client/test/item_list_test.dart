import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/letter_rail.dart';
import 'package:client/scope.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/item_list_view.dart';
import 'package:client/screens/open_item.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

String? highlighted(WidgetTester tester) => tester
    .widgetList<ItemCard>(find.byType(ItemCard))
    .where((card) => card.isFocused)
    .map((card) => card.item.name)
    .firstOrNull;

void main() {
  /// Opens the library, with the remote on its first film.
  Future<TestContext> open(WidgetTester tester, [Map<String, Object?> answers = const {}]) async {
    final ctx = TestContext(tester, answers);
    await ctx.start();
    await ctx.press([up, right, select]);
    return ctx;
  }

  Uri lastList(TestContext ctx) => ctx.server.to('/Items').last.uri;

  final names = {
    'GET /Items/Filters': {
      'Genres': ['Comedy', 'Drama'],
      'Years': [1999, 2004],
    },
  };

  group('sorting', () {
    testWidgets('turns around when the order in force is chosen again', (tester) async {
      final ctx = await open(tester);

      await ctx.press([up, select, select]);

      expect(lastList(ctx).queryParametersAll['sortBy'], ['SortName']);
      expect(lastList(ctx).queryParameters['sortOrder'], 'Descending');
      await ctx.press([select, select]);
      expect(lastList(ctx).queryParameters['sortOrder'], 'Ascending');
      await ctx.finish();
    });
  });

  group('filtering', () {
    testWidgets('narrows the list down by several choices of a group once it is left', (tester) async {
      final ctx = await open(tester);
      final before = ctx.server.to('/Items').length;

      await ctx.press([up, right, select]);
      await ctx.press([select, down, select, down, select]);
      expect(ctx.server.to('/Items'), hasLength(before));
      await ctx.back();

      // Watched and unwatched rule each other out, so the later one counts.
      expect(lastList(ctx).queryParametersAll['filters'], ['IsUnplayed', 'IsFavorite']);
      expect(find.text('Unwatched, Favourites'), findsOneWidget);
      await ctx.back();
      expect(find.text('Filter: 1'), findsOneWidget);
      await ctx.press([down]);
      expect(highlighted(tester), 'Film 0');
      await ctx.finish();
    });

    testWidgets('offers what is in the library', (tester) async {
      final ctx = await open(tester, names);

      await ctx.press([up, right, select]);
      await ctx.press([down, down, down, select]);
      expect(find.text('Comedy'), findsOneWidget);
      await ctx.press([down, select]);
      await ctx.back();

      expect(ctx.server.to('/Items/Filters').single.uri.queryParameters['parentId'], 'films');
      expect(lastList(ctx).queryParametersAll['genres'], ['Drama']);
      await ctx.finish();
    });

    testWidgets('says so when there is nothing to choose from', (tester) async {
      final ctx = await open(tester, {'GET /Items/Filters': const <String, Object?>{}});

      await ctx.press([up, right, select]);
      await ctx.press([down, down, down, select]);

      expect(find.text('Nothing to choose from'), findsOneWidget);
      await ctx.back();
      expect(find.text('Spoken language'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('can ask again for choices that failed to load', (tester) async {
      final ctx = await open(tester, {'GET /Items/Filters': const ServerUnreachable('')});
      await ctx.press([up, right, select]);
      await ctx.press([down, down, down, select]);
      expect(find.text("Can't reach your server"), findsOneWidget);

      ctx.server.answers.addAll(names);
      await ctx.press([select]);

      expect(find.text('Comedy'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is cleared from the menu', (tester) async {
      final ctx = await open(tester);
      await ctx.press([up, right, select]);
      await ctx.press([select, select]);
      await ctx.back();

      await ctx.press([for (var i = 0; i < 12; i++) down]);
      await ctx.press([select]);

      expect(lastList(ctx).queryParameters, isNot(contains('filters')));
      expect(find.text('Clear filters'), findsNothing);
      await ctx.finish();
    });

    testWidgets('is cleared from an empty list, which keeps the focus', (tester) async {
      final ctx = await open(tester, {
        'GET /Items': (ApiRequest request) =>
            request.uri.queryParameters.containsKey('filters') ? newPage(const []) : newPage([newFilm(1)]),
      });
      await ctx.press([up, right, select]);
      await ctx.press([select, select]);
      await ctx.back();
      await ctx.back();
      expect(find.text('Nothing matches'), findsOneWidget);

      await ctx.press([down, select]);

      expect(highlighted(tester), 'Film 1');
      await ctx.finish();
    });
  });

  testWidgets('puts the remote on the buttons above when there is nothing in it', (tester) async {
    var items = <Object?>[];
    final ctx = await open(tester, {
      'GET /Items': (ApiRequest _) => {'Items': items, 'TotalRecordCount': items.length},
    });

    expect(find.text('Nothing here yet'), findsOneWidget);
    await ctx.press([down, select]);
    expect(find.text('Sort'), findsOneWidget);
    await ctx.back();

    items = [
      {'Id': 'one', 'Name': 'One', 'Type': 'Movie'},
    ];
    await ctx.press([select, down, select]);
    await ctx.press([down]);
    expect(highlighted(tester), 'One');
    await ctx.finish();
  });

  group('letters', () {
    final toLastColumn = [for (var i = 0; i < 6; i++) right];

    /// A hundred films, of which forty come before B and twenty start with it.
    Object? newList(ApiRequest request) {
      final asked = request.uri.queryParameters;
      final start = int.parse(asked['startIndex'] ?? '0');
      final total = switch (asked) {
        {'nameLessThan': 'B'} => 40,
        {'nameStartsWith': 'B'} => 20,
        _ => 100,
      };
      return newPage([for (var i = start; i < start + 60 && i < total; i++) newFilm(i)], total: total);
    }

    Future<void> sortBy(TestContext ctx, String order) async {
      await ctx.press([up, left, left, select]);
      await ctx.choose(order);
    }

    testWidgets('are reached from the right edge, and left the same way', (tester) async {
      final ctx = await open(tester);
      await ctx.press(toLastColumn);
      expect(highlighted(tester), 'Film 6');

      await ctx.press([right]);
      expect(highlighted(tester), isNull);
      await ctx.press([left]);

      expect(highlighted(tester), 'Film 6');
      await ctx.finish();
    });

    testWidgets('go to a place in the whole list', (tester) async {
      final ctx = await open(tester, {'GET /Items': newList});

      await ctx.press([...toLastColumn, right, down, down, select]);
      expect(find.text('100 items'), findsOneWidget);
      await ctx.press([left]);
      expect(highlighted(tester), 'Film 40');
      await ctx.press([up]);
      expect(highlighted(tester), 'Film 33');

      expect(
        ctx.server.to('/Items').where((request) => request.uri.queryParameters.containsKey('nameStartsWith')),
        isEmpty,
      );
      await ctx.finish();
    });

    testWidgets('go to the first of its names from the top, also from Z to A', (tester) async {
      final ctx = await open(tester, {'GET /Items': newList});
      await ctx.press([up, select, select, down]);

      await ctx.press([...toLastColumn, right, down, down, select, left]);

      expect(highlighted(tester), 'Film 40');
      expect(lastList(ctx).queryParameters['sortOrder'], 'Descending');
      await ctx.finish();
    });

    testWidgets('leave the highlight alone when it moved on before the answer', (tester) async {
      final ctx = await open(tester, {'GET /Items': newList});
      final answer = ctx.server.answers['GET /Items'] = Completer<Object?>();
      await ctx.press([...toLastColumn, right, down, down, select, left, left]);
      expect(highlighted(tester), 'Film 5');

      answer.complete(newPage(const [], total: 40));
      await ctx.settle();

      expect(highlighted(tester), 'Film 5');
      await ctx.finish();
    });

    testWidgets('say so when the server does not answer', (tester) async {
      final ctx = await open(tester);
      ctx.server.answers['GET /Items'] = 500;

      await ctx.press([...toLastColumn, right, down, select]);

      expect(find.text('Something went wrong'), findsOneWidget);
      await ctx.press([left]);
      expect(highlighted(tester), 'Film 6');
      await ctx.finish();
    });

    testWidgets('stop at the edge of the grid while the key is held', (tester) async {
      final ctx = await open(tester);
      await tester.sendKeyDownEvent(right);
      for (var i = 0; i < 9; i++) {
        await tester.sendKeyRepeatEvent(right);
      }
      await tester.sendKeyUpEvent(right);
      await ctx.settle();

      expect(highlighted(tester), 'Film 6');
      await ctx.finish();
    });

    testWidgets('cut down a list in another order, until chosen again', (tester) async {
      final ctx = await open(tester);
      await sortBy(ctx, 'Rating');
      await ctx.press([down, ...toLastColumn, right, select]);
      expect(lastList(ctx).queryParameters['nameLessThan'], 'A');

      await ctx.press([select]);
      expect(lastList(ctx).queryParameters, isNot(contains('nameLessThan')));
      await ctx.press([left]);

      expect(highlighted(tester), 'Film 0');
      await ctx.finish();
    });

    testWidgets('no longer cut the list down once it is in the order of names', (tester) async {
      final ctx = await open(tester);
      await sortBy(ctx, 'Rating');
      await ctx.press([down, ...toLastColumn, right, down, down, select]);
      expect(lastList(ctx).queryParameters['nameStartsWith'], 'B');

      await ctx.press([left]);
      await sortBy(ctx, 'Recently added');
      expect(lastList(ctx).queryParameters['nameStartsWith'], 'B');
      await ctx.press([down]);
      await sortBy(ctx, 'Name');

      expect(lastList(ctx).queryParameters, isNot(contains('nameStartsWith')));
      await ctx.finish();
    });

    testWidgets('are left out of a short list', (tester) async {
      final ctx = await open(tester, {
        'GET /Items': newPage([newFilm(1), newFilm(2)]),
      });

      expect(find.byType(LetterRail), findsNothing);
      await ctx.press([right, right]);
      expect(highlighted(tester), 'Film 2');
      await ctx.finish();
    });
  });

  group('the look', () {
    testWidgets('changes behind the menu', (tester) async {
      final ctx = await open(tester);

      await ctx.press([up, right, right, select]);
      await ctx.press([select, down, select]);
      expect(tester.widget<ItemCard>(find.byType(ItemCard).first).shape, CardShape.wide);
      await ctx.back();
      await ctx.press([down, right]);

      expect(highlighted(tester), 'Film 1');
      expect(tester.widget<ItemCard>(find.byType(ItemCard).first).hasTitle, isFalse);
      // Not under the card any more, but above the list.
      expect(find.text('Film 1 · 2001'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('playing', () {
    testWidgets('starts with the first and goes on in the order shown', (tester) async {
      final ctx = await open(tester);

      await ctx.press([up, right, right, right, select]);

      expect(ctx.server.to('/Items/m0/PlaybackInfo'), hasLength(1));
      await ctx.press([LogicalKeyboardKey.mediaTrackNext]);
      expect(ctx.server.to('/Items/m1/PlaybackInfo'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('leaves the play key to music that is already playing', (tester) async {
      final song = newFilm(9, extra: const {'Type': 'Audio', 'MediaType': 'Audio'});
      final ctx = await open(tester, {'GET /Items/m9': song});
      await SessionScope.of(tester.element(find.byType(ItemListView))).player.playAll([BaseItemDto(song)]);
      await ctx.settle();

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('asks for a random order to shuffle', (tester) async {
      final ctx = await open(tester);

      await ctx.press([up, right, right, right, right, select]);

      expect(lastList(ctx).queryParameters['sortBy'], 'Random');
      expect(lastList(ctx).queryParameters['limit'], '$queueLimit');
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('stays away when someone went on before it could start', (tester) async {
      final ctx = await open(tester);
      final answer = ctx.server.answers['GET /Items'];
      final held = Completer<Object?>();
      ctx.server.answers['GET /Items'] = held;

      await ctx.press([up, right, right, right, right, select]);
      ctx.server.answers['GET /Items'] = answer;
      await ctx.press([down, select]);
      expect(find.byType(DetailsScreen), findsOneWidget);
      held.complete(newPage([newFilm(1)]));
      await ctx.settle();

      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });

    testWidgets('says why it cannot, and can be tried again', (tester) async {
      final ctx = await open(tester);
      final answer = ctx.server.answers['GET /Items'];
      ctx.server.answers['GET /Items'] = const ServerUnreachable('');

      await ctx.press([up, right, right, right, right, select]);
      expect(find.text("Can't reach your server"), findsOneWidget);
      ctx.server.answers['GET /Items'] = answer;
      await ctx.press([select]);

      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('is not offered to someone who may not', (tester) async {
      final ctx = await open(tester, {
        'GET /Users/Me': {
          'Id': 'u1',
          'Policy': {'EnableMediaPlayback': false},
        },
      });

      expect(find.bySemanticsLabel('Shuffle'), findsNothing);
      await ctx.finish();
    });
  });

  group('a surprise', () {
    const toButton = [up, right, right, right, right, right];

    testWidgets('opens the page of a title', (tester) async {
      final ctx = await open(tester);

      await ctx.press([...toButton, select]);

      expect(lastList(ctx).queryParameters['sortBy'], 'Random');
      expect(find.byType(DetailsScreen), findsOneWidget);
      await ctx.back();
      expect(find.bySemanticsLabel('Surprise me'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('stays away when someone went on before it came', (tester) async {
      final ctx = await open(tester);
      final answer = ctx.server.answers['GET /Items'];
      final held = Completer<Object?>();
      ctx.server.answers['GET /Items'] = held;

      await ctx.press([...toButton, select]);
      ctx.server.answers['GET /Items'] = answer;
      await ctx.press([down, select]);
      held.complete(newPage([newFilm(2)]));
      await ctx.settle();

      expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen, skipOffstage: false)).itemId, 'm0');
      await ctx.finish();
    });

    testWidgets('says why there is none, and can be tried again', (tester) async {
      final ctx = await open(tester);
      final answer = ctx.server.answers['GET /Items'];
      ctx.server.answers['GET /Items'] = const ServerUnreachable('');

      await ctx.press([...toButton, select]);
      expect(find.text("Can't reach your server"), findsOneWidget);
      ctx.server.answers['GET /Items'] = answer;
      await ctx.press([select]);

      expect(find.byType(DetailsScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is not offered where there is only one title', (tester) async {
      final ctx = await open(tester, {
        'GET /Items': newPage([newFilm(1)]),
      });

      expect(find.bySemanticsLabel('Surprise me'), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('says why titles are missing, and gets them once the server is back', (tester) async {
    var isAway = true;
    final ctx = await open(tester, {
      'GET /Items': (ApiRequest request) {
        final start = int.parse(request.uri.queryParameters['startIndex'] ?? '0');
        return isAway && start > 0
            ? throw const ServerUnreachable('')
            : newPage([for (var i = start; i < start + 60 && i < 100; i++) newFilm(i)], total: 100);
      },
    });
    await ctx.press([for (var i = 0; i < 9; i++) down]);
    expect(highlighted(tester), isNull);
    expect(find.text("Can't reach your server"), findsOneWidget);

    isAway = false;
    await ctx.settle(const Duration(seconds: 6));

    expect(highlighted(tester), 'Film 63');
    expect(find.text('100 items'), findsOneWidget);
    await ctx.finish();
  });

  group('the titles after those in sight', () {
    /// A library whose first 60 films are there. [ahead] answers for the others.
    Future<TestContext> openLong(WidgetTester tester, Object? Function(int start) ahead) => open(tester, {
      'GET /Items': (ApiRequest request) => switch (int.parse(request.uri.queryParameters['startIndex'] ?? '0')) {
        0 => newPage([for (var i = 0; i < 60; i++) newFilm(i)], total: 300),
        final start => ahead(start),
      },
    });
    Map<String, Object?> after(int start, {int total = 300}) =>
        newPage([for (var i = start; i < start + 60 && i < total; i++) newFilm(i)], total: total);

    testWidgets('are not missed before the remote gets to them, when they cannot be had', (tester) async {
      final asked = <int>[];
      final ctx = await openLong(tester, (start) {
        asked.add(start);
        return const ApiResponse(500);
      });

      await ctx.press([down]);
      expect(asked, [60]);
      expect(find.text('Something went wrong'), findsNothing);
      expect(find.byType(EmptyCard, skipOffstage: false), findsNothing);
      await ctx.press([for (var i = 0; i < 7; i++) down]);

      expect(find.text('Something went wrong'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leave the remote where it is when there are fewer or more of them than before', (tester) async {
      for (final total in [61, 900]) {
        final ctx = await openLong(tester, (start) => after(start, total: total));

        await ctx.press([down, right]);

        expect(find.text('$total items'), findsOneWidget);
        expect(highlighted(tester), 'Film 8');
        await ctx.finish();
      }
    });
  });

  testWidgets('keeps the remote on the same film when others arrive before it', (tester) async {
    var added = 0;
    final ctx = await open(tester, {
      'GET /Items': (ApiRequest _) =>
          newPage([for (var i = 50; i < 50 + added; i++) newFilm(i), for (var i = 0; i < 9; i++) newFilm(i)]),
    });
    await ctx.press([right, right]);

    added = 8;
    ctx.socket.emit(SessionMessageType.libraryChanged);
    await ctx.settle(const Duration(seconds: 3));

    expect(highlighted(tester), 'Film 2');
    await ctx.press([left]);
    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('moves by a screen with the channel keys', (tester) async {
    final ctx = await open(tester);

    await ctx.press([right, LogicalKeyboardKey.channelDown]);
    expect(highlighted(tester), 'Film 15');
    await ctx.press([LogicalKeyboardKey.channelUp]);

    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('holds the focus while loading and after failing', (tester) async {
    final ctx = await open(tester, {'GET /Items': const ServerUnreachable('')});
    expect(find.text("Can't reach your server"), findsOneWidget);

    ctx.server.answers['GET /Items'] = newPage([newFilm(1)]);
    await ctx.press([select]);

    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('any list can be a page of its own, with its name above', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    final context = tester.element(find.byType(ItemCard).first);

    openList(
      context,
      title: 'Rainy days',
      query: const ItemQuery(tags: ['rain']),
    );
    await ctx.settle();

    expect(find.text('Rainy days'), findsOneWidget);
    expect(lastList(ctx).queryParameters['tags'], 'rain');
    expect(highlighted(tester), 'Film 0');
    await ctx.back();
    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('a genre opens as the list of what is in it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    openItem(
      tester.element(find.byType(ItemCard).first),
      const BaseItemDto({'Id': 'g1', 'Name': 'Comedy', 'Type': 'Genre'}),
    );
    await ctx.settle();

    expect(lastList(ctx).queryParameters['genreIds'], 'g1');
    await ctx.finish();
  });
}
