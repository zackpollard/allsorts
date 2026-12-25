import 'package:client/components/item_card.dart';
import 'package:client/components/item_grid.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _collection = <String, Object?>{'Id': 'box', 'Name': 'Rain', 'Type': 'BoxSet'};
const _series = <String, Object?>{'Id': 'series', 'Name': 'Harbour', 'Type': 'Series'};

Future<TestContext> _open(
  WidgetTester tester,
  List<Map<String, Object?>> contents, {
  bool canManage = true,
  Map<String, Object?> answers = const {},
}) => TestContext.onPageOf(tester, _collection, {
  'GET /Users/Me': {
    'Id': 'u1',
    'Policy': {'EnableMediaPlayback': true, 'EnableCollectionManagement': canManage},
  },
  'GET /Items': (ApiRequest request) => newPage(request.uri.queryParameters['parentId'] == 'box' ? contents : const []),
  'GET /Items/series': _series,
  ...answers,
});

String _focused(WidgetTester tester) =>
    tester.widgetList<ItemCard>(find.byType(ItemCard)).singleWhere((card) => card.isFocused).item.id!;

void main() {
  testWidgets('shows what is in it by kind, each in the order of the collection', (tester) async {
    final ctx = await _open(tester, [newFilm(2), _series, newFilm(1)]);
    expect(find.text('Films'), findsOneWidget);

    await ctx.press([down]);
    expect(_focused(tester), 'm2');
    expect(find.text('Series'), findsOneWidget);
    await ctx.press([down, select]);

    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen)).itemId, 'series');
    await ctx.finish();
  });

  testWidgets('shows a grid when everything in it is of one kind', (tester) async {
    final ctx = await _open(tester, [for (var i = 20; i > 0; i--) newFilm(i)]);

    await ctx.press([down, down]);
    expect(find.byType(ItemGrid), findsOneWidget);
    expect(find.text('Films'), findsNothing);
    final second = _focused(tester);
    await ctx.press([up, up, down]);

    expect(second, isNot('m20'));
    expect(_focused(tester), 'm20');
    await ctx.finish();
  });

  testWidgets('does not call a long one empty when the server is lost halfway', (tester) async {
    final films = [for (var i = 1; i <= 20; i++) newFilm(i)];
    var isLost = true;
    final ctx = await _open(
      tester,
      const [],
      answers: {
        'GET /Items': (ApiRequest request) => switch (request.uri.queryParameters) {
          {'parentId': 'box', 'limit': '500'} => newPage(films, total: 501),
          {'parentId': 'box'} => isLost ? throw const ServerUnreachable('') : newPage(films),
          _ => newPage(const []),
        },
      },
    );
    expect(find.text('Play'), findsOneWidget);
    expect(find.textContaining('Nothing in it yet'), findsNothing);

    isLost = false;
    await tester.pump(retryDelay);
    await ctx.settle();

    expect(find.byType(ItemCard), findsWidgets);
    await ctx.finish();
  });

  testWidgets('plays what is highlighted in the grid with the play key', (tester) async {
    final ctx = await _open(tester, [for (var i = 1; i <= 20; i++) newFilm(i)]);

    await ctx.press([down, right, LogicalKeyboardKey.mediaPlayPause]);

    expect(ctx.server.to('/Items/m2/PlaybackInfo'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('keeps the highlight in the grid when something changes, and when something goes', (tester) async {
    final contents = [for (var i = 1; i <= 40; i++) newFilm(i)];
    final ctx = await _open(
      tester,
      contents,
      answers: {
        'POST /UserPlayedItems/m17': const <String, Object?>{'Played': true},
        'DELETE /Collections/box/Items': (ApiRequest _) => contents.removeAt(16),
      },
    );
    await ctx.press([down, down, down, right, right]);
    expect(_focused(tester), 'm17');

    await ctx.hold(select);
    await ctx.choose('Mark as watched');
    expect(_focused(tester), 'm17');

    await ctx.hold(select);
    await ctx.choose('Remove from this collection');
    expect(_focused(tester), 'm18');
    await ctx.finish();
  });

  testWidgets('lets go of something, and the highlight goes to what comes after', (tester) async {
    final contents = [newFilm(1), newFilm(2), _series];
    final ctx = await _open(
      tester,
      contents,
      answers: {'DELETE /Collections/box/Items': (ApiRequest _) => contents.removeAt(0)},
    );
    await ctx.press([down]);
    await ctx.hold(select);

    await ctx.choose('Remove from this collection');

    expect(ctx.server.changes, ['DELETE /Collections/box/Items?ids=m1']);
    expect(_focused(tester), 'm2');
    await ctx.finish();
  });

  testWidgets('keeps the highlight when the last of a kind goes', (tester) async {
    final contents = [
      newFilm(1),
      _series,
      newFilm(3, extra: const {'Type': 'Video'}),
    ];
    final ctx = await _open(
      tester,
      contents,
      answers: {'DELETE /Collections/box/Items': (ApiRequest _) => contents.removeAt(0)},
    );
    await ctx.press([down]);
    await ctx.hold(select);

    await ctx.choose('Remove from this collection');

    expect(_focused(tester), 'series');
    await ctx.finish();
  });

  testWidgets('is only changed by those who may', (tester) async {
    final ctx = await _open(tester, [newFilm(1), _series], canManage: false);
    await ctx.press([down]);
    await ctx.hold(select);

    expect(ctx.choices, isNot(contains('Remove from this collection')));
    await ctx.finish();
  });

  testWidgets('does not say how to fill it to someone who may not', (tester) async {
    final ctx = await _open(tester, const [], canManage: false);

    expect(find.text('Nothing in it yet'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('says how to fill an empty one', (tester) async {
    final ctx = await _open(tester, const []);

    expect(find.textContaining('Hold OK on a film'), findsOneWidget);
    expect(find.text('Play'), findsNothing);
    await ctx.press([down, right, select]);
    expect(ctx.choices, isNotEmpty);
    await ctx.finish();
  });

  group('under a finger', () {
    /// Opens a collection of so many [films] there. Their pages come as long as [isUp] says so.
    Future<TestContext> onScreen(
      WidgetTester tester, {
      required int films,
      Size size = const Size(390, 844),
      bool Function(int start)? isUp,
    }) async {
      final ctx = TestContext(tester, {
        'GET /Items/box': {..._collection, 'Overview': 'Films about rain.'},
        'GET /Items': (ApiRequest request) {
          final query = request.uri.queryParameters;
          final (start, limit) = (int.parse(query['startIndex'] ?? '0'), int.parse(query['limit'] ?? '1000'));
          if (query['parentId'] != 'box') {
            return newPage(const []);
          }

          return isUp?.call(start) ?? true
              ? newPage([for (var i = start + 1; i <= start + limit && i <= films; i++) newFilm(i)], total: films)
              : const ApiResponse(500);
        },
        for (var i = 1; i <= films; i++) 'GET /Items/m$i': newFilm(i),
      });
      await ctx.start(phone: size, edges: const EdgeInsets.only(top: 47, bottom: 34));
      ctx.services.hands!.useFinger();
      openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(_collection));
      await ctx.settle();
      return ctx;
    }

    Future<void> goDown(TestContext ctx, {required int times}) async {
      final Size(:width, :height) = ctx.tester.view.physicalSize;
      for (var i = 0; i < times; i++) {
        await ctx.fingers.throwAcross(Offset(width / 2, height * 0.85), Offset(width / 2, height * 0.25));
        await ctx.settle();
      }
    }

    for (final (form, size, columns) in [
      ('a phone', const Size(390, 844), 3),
      ('a tablet', const Size(820, 1180), 4),
      ('a tablet on its side', const Size(1180, 820), 6),
    ]) {
      testWidgets('has its cards as a part of the page on $form, all the way to the last', (tester) async {
        final ctx = await onScreen(tester, films: 40, size: size);
        final first = tester.getRect(find.text('Film 1').last);
        expect(tester.getRect(find.text('Film $columns').last).top, first.top);
        expect(tester.getRect(find.text('Film ${columns + 1}').last).top, greaterThan(first.bottom));

        await goDown(ctx, times: 12);
        expect(find.text('Films about rain.').hitTestable(), findsNothing);
        await ctx.fingers.tap(tester.getCenter(find.text('Film 40').last));
        await ctx.settle();

        expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen).last).itemId, 'm40');
        await ctx.finish();
      });
    }

    testWidgets('asks again for cards that did not come, when one is touched and when they come back', (tester) async {
      var isUp = false;
      final ctx = await onScreen(tester, films: 600, isUp: (start) => isUp || start == 0);
      final blank = find.byType(EmptyCard).hitTestable();
      Future<void> pullUntil({required bool isBlank, required double by}) async {
        final middle = tester.view.physicalSize.center(Offset.zero);
        while (blank.evaluate().isNotEmpty != isBlank) {
          await ctx.fingers.pull(middle, middle + Offset(0, by));
          await ctx.settle();
        }
      }

      await pullUntil(isBlank: true, by: -300);
      isUp = true;
      await ctx.settle();
      expect(blank, findsWidgets);
      await ctx.fingers.tap(tester.getCenter(blank.first));
      await ctx.settle();
      expect(blank, findsNothing);

      isUp = false;
      await pullUntil(isBlank: true, by: -300);
      await pullUntil(isBlank: false, by: 400);
      final middle = tester.view.physicalSize.center(Offset.zero);
      await ctx.fingers.pull(middle, middle + const Offset(0, 400));
      await ctx.fingers.pull(middle, middle + const Offset(0, 400));
      isUp = true;
      for (var i = 0; i < 4; i++) {
        await ctx.fingers.pull(middle, middle - const Offset(0, 400));
        await ctx.settle();
      }
      expect(blank, findsNothing);
      await ctx.finish();
    });

    testWidgets('says that nothing came, and tries again', (tester) async {
      var limits = 0;
      var isUp = false;
      final ctx = await onScreen(tester, films: 600, isUp: (start) => limits++ == 0 || isUp);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);

      isUp = true;
      await ctx.fingers.tap(tester.getCenter(find.text('Try again')));
      await ctx.settle();

      expect(find.text('Try again'), findsNothing);
      expect(find.text('Film 1').hitTestable(), findsWidgets);
      await ctx.finish();
    });
  });
}
