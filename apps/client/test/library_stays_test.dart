import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/spinner.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

void main() {
  String? highlighted(WidgetTester tester) => tester
      .widgetList<ItemCard>(find.byType(ItemCard))
      .where((card) => card.isFocused)
      .map((card) => card.item.name)
      .firstOrNull;

  List<String> titles(WidgetTester tester) => [
    for (final card in tester.widgetList<ItemCard>(find.byType(ItemCard))) card.item.name!,
  ];

  Map<String, Object?> films(Iterable<int> numbers, {Set<int> watched = const {}, int? total}) => newPage([
    for (final i in numbers)
      newFilm(
        i,
        extra: {
          if (watched.contains(i)) 'UserData': {'Played': true},
        },
      ),
  ], total: total);

  final all = films([for (var i = 1; i <= 60; i++) i], total: 100);

  /// Goes deep into the library of films and back to the home tab. From then on the server has yet to answer.
  Future<(TestContext, Completer<Object?>)> leave(WidgetTester tester) async {
    final ctx = TestContext(tester, {'GET /Items': all});
    await ctx.start();
    await ctx.press([up, right, select, down, down, down]);
    await ctx.back();
    await ctx.press([left]);
    expect(titles(tester), isNot(contains('Film 40')));
    final held = ctx.server.answers['GET /Items'] = Completer<Object?>();
    ctx.server.requests.clear();
    return (ctx, held);
  }

  testWidgets('a library is there at once on coming back to it, at its top', (tester) async {
    final (ctx, held) = await leave(tester);

    await ctx.press([right]);
    expect(titles(tester).take(3), ['Film 1', 'Film 2', 'Film 3']);
    expect(find.text('100 items'), findsOneWidget);
    expect(find.byType(Spinner), findsNothing);
    await ctx.press([select]);
    expect(highlighted(tester), 'Film 1');
    held.complete(all);
    await ctx.settle();

    expect(ctx.server.to('/Items'), hasLength(1));
    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('what was watched, added and deleted meanwhile is right with the first answer', (tester) async {
    final (ctx, held) = await leave(tester);
    await ctx.press([right]);

    held.complete(films([99, 1, 3, 4], watched: {3}));
    await ctx.settle();

    expect(titles(tester), ['Film 99', 'Film 1', 'Film 3', 'Film 4']);
    expect(
      [
        for (final card in tester.widgetList<ItemCard>(find.byType(ItemCard)))
          if (card.item.isPlayed) card.item.name,
      ],
      ['Film 3'],
    );
    await ctx.press([select]);
    expect(highlighted(tester), 'Film 99');
    expect(ctx.server.to('/Items'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('the remote stays on the film it was already on when others come before it', (tester) async {
    final (ctx, held) = await leave(tester);
    await ctx.press([right, select]);

    held.complete(films([99, 1, 2, 3]));
    await ctx.settle();

    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('one that is empty by now says so', (tester) async {
    final (ctx, held) = await leave(tester);
    await ctx.press([right, select]);

    held.complete(films(const []));
    await ctx.settle();

    expect(titles(tester), isEmpty);
    expect(find.text('Nothing here yet'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('its titles stay while the server cannot be reached', (tester) async {
    final (ctx, held) = await leave(tester);
    await ctx.press([right]);

    held.completeError(const ServerUnreachable(''));
    ctx.server.answers['GET /Items'] = films([99]);
    await ctx.settle();
    expect(titles(tester), contains('Film 1'));
    expect(find.text("Can't reach your server"), findsOneWidget);
    await ctx.settle(retryDelay);

    expect(titles(tester), ['Film 99']);
    expect(find.text("Can't reach your server"), findsNothing);
    await ctx.finish();
  });

  testWidgets('one that had failed starts anew, without its old message', (tester) async {
    final ctx = TestContext(tester, {'GET /Items': 500});
    await ctx.start();
    await ctx.press([up, right, select]);
    expect(find.text('Something went wrong'), findsOneWidget);
    await ctx.back();
    await ctx.press([left]);
    ctx.server.answers['GET /Items'] = Completer<Object?>();

    await ctx.press([right]);

    expect(find.text('Something went wrong'), findsNothing);
    expect(titles(tester), isEmpty);
    await ctx.finish();
  });

  testWidgets('is asked for anew when its order was changed on another device', (tester) async {
    final (ctx, _) = await leave(tester);
    ctx.server.answers['GET /DisplayPreferences/usersettings'] = {
      'CustomPrefs': {'films-movies': '{"SortBy": "DateCreated", "SortOrder": "Descending"}'},
    };
    await ctx.session.profile.reload();

    await ctx.press([right]);

    expect(titles(tester), isEmpty);
    expect(ctx.server.to('/Items').single.uri.queryParametersAll['sortBy'], ['DateCreated', 'SortName']);
    await ctx.finish();
  });

  testWidgets('someone else never sees it', (tester) async {
    final (ctx, _) = await leave(tester);
    await ctx.services.accounts.signIn(
      Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Amy', token: 't2'),
      address: Uri.parse('http://server'),
    );
    await ctx.settle();

    await ctx.press([up, right]);

    expect(ctx.server.to('/Items'), hasLength(1));
    expect(titles(tester), isEmpty);
    await ctx.finish();
  });
}
