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

  testWidgets('has its grid as a part of the page on a phone, all the way to what comes after it', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items/box': {..._collection, 'Overview': 'Films about rain.'},
      'GET /Items': (ApiRequest request) => newPage(
        request.uri.queryParameters['parentId'] == 'box' ? [for (var i = 1; i <= 30; i++) newFilm(i)] : const [],
      ),
      'GET /Items/m30': newFilm(30),
    });
    await ctx.start(phone: const Size(390, 844), edges: const EdgeInsets.only(top: 47, bottom: 34));
    ctx.services.hands!.useFinger();
    openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(_collection));
    await ctx.settle();
    expect(find.byType(ItemGrid), findsNothing);
    expect(tester.getRect(find.text('Film 1').last).top, tester.getRect(find.text('Film 3').last).top);
    expect(tester.getRect(find.text('Film 4').last).top, greaterThan(tester.getRect(find.text('Film 1').last).bottom));

    for (var i = 0; i < 8; i++) {
      await ctx.fingers.throwAcross(const Offset(200, 700), const Offset(200, 200));
      await ctx.settle();
    }
    expect(find.text('Films about rain.'), findsNothing);
    await ctx.fingers.tap(tester.getCenter(find.text('Film 30').last));
    await ctx.settle();

    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen).last).itemId, 'm30');
    await ctx.finish();
  });
}
