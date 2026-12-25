import 'dart:async';

import 'package:client/components/item_grid.dart';
import 'package:client/screens/library_view.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted;

Map<String, Object?> _newView(String id, String name) => {
  'Id': id,
  'Name': name,
  'Type': 'CollectionFolder',
  'CollectionType': 'movies',
};

const _path = '/UserViews';
final _all = [_newView('films', 'Films'), _newView('classics', 'Classics'), _newView('stories', 'Stories')];

void main() {
  /// Opens the app once more, after a time when there were [_all] of these libraries. The server has yet to say which
  /// there are now.
  Future<(TestContext, Completer<Object?>)> open(WidgetTester tester) async {
    final ctx = TestContext(tester, {'GET $_path': newPage(_all)});
    await ctx.start();
    await ctx.finish();
    final held = ctx.server.answers['GET $_path'] = Completer<Object?>();
    ctx.server.requests.clear();
    await ctx.start();
    return (ctx, held);
  }

  List<String> tabs() => [
    for (final name in ['Films', 'Movies', 'Classics', 'Stories', 'New'])
      if (find.text(name).evaluate().isNotEmpty) name,
  ];

  testWidgets('are there before the server says which libraries there are, and nothing is asked about them', (
    tester,
  ) async {
    final (ctx, held) = await open(tester);
    expect(tabs(), ['Films', 'Classics', 'Stories']);

    await ctx.press([up, right]);
    expect(ctx.isHighlighted('Films'), isTrue);
    await ctx.press([down]);
    expect(find.byType(LibraryView), findsNothing);
    expect([
      for (final path in ['/Items', '/Items/Latest', '/UserItems/Resume']) ...ctx.server.to(path),
    ], isEmpty);

    held.complete(newPage(_all));
    await ctx.settle();
    expect(find.byType(ItemGrid), findsOneWidget);
    await ctx.press([down]);
    expect(highlighted(tester), 'Film 7');
    await ctx.finish();
  });

  testWidgets('the remote on home gets to the rows once they are there', (tester) async {
    final (ctx, held) = await open(tester);

    held.complete(newPage(_all));
    await ctx.settle();

    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('a library that is gone by now has no tab and no row', (tester) async {
    final (ctx, held) = await open(tester);

    held.complete(newPage([_all.first]));
    await ctx.settle();

    expect(tabs(), ['Films']);
    expect(ctx.server.to('/Items/Latest').map((request) => request.uri.queryParameters['parentId']), ['films']);
    await ctx.finish();
  });

  for (final (what, now, highlight) in [
    ('another comes before it', [_newView('new', 'New'), ..._all], 'Classics'),
    ('others go', [_all[1]], 'Classics'),
    ('they move', [..._all.reversed], 'Classics'),
    ('it has another name and place', [_newView('classics', 'New'), _all.first, _all.last], 'New'),
    ('it is gone', [_all.first, _all.last], 'Stories'),
  ]) {
    testWidgets('the highlight stays on its library when $what, also on the way to opening it', (tester) async {
      final (ctx, held) = await open(tester);
      await ctx.press([up, right]);

      await tester.sendKeyEvent(right);
      await tester.pump(const Duration(milliseconds: 100));
      expect(ctx.isHighlighted('Classics'), isTrue);
      held.complete(newPage(now));
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctx.isHighlighted(highlight), isTrue);
      await ctx.settle();
      expect(ctx.isHighlighted(highlight), isTrue);
      await ctx.press([down]);

      final view = tester.widget<LibraryView>(find.byType(LibraryView)).view;
      expect(view.name, highlight);
      await ctx.finish();
    });
  }

  group('when the server cannot be reached', () {
    Future<void> expectFailure(TestContext ctx) async {
      expect(tabs(), isEmpty);
      for (final label in ['Try again', 'Find the server', 'Switch person']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(ctx.isHighlighted('Try again'), isTrue);
    }

    for (final (where, keys) in [
      ('on home', const []),
      ('in the bar', [up, right]),
      ('in a library', [up, right, down]),
      ('in the settings', [up, for (var i = 0; i < 9; i++) right, down, down]),
    ]) {
      testWidgets('the message takes the place of the tabs, and the remote $where goes to it', (tester) async {
        final (ctx, held) = await open(tester);
        await ctx.press([...keys]);

        held.completeError(const ServerUnreachable(''));
        await ctx.settle();
        await expectFailure(ctx);
        ctx.server.answers['GET $_path'] = newPage(_all);
        await ctx.settle(retryDelay);

        expect(tabs(), hasLength(3));
        expect(highlighted(tester), 'Film 1');
        await ctx.finish();
      });
    }

    testWidgets('a page in front keeps the remote, and Back leads to the message', (tester) async {
      final (ctx, held) = await open(tester);
      ctx.server.answers['GET $_path'] = const ServerUnreachable('');
      await ctx.openSettings('About Everyfin');

      held.completeError(const ServerUnreachable(''));
      await ctx.settle();
      await ctx.press([down]);
      expect(find.text('Send a report'), findsOneWidget);
      await ctx.back();

      expect(find.byType(SettingsView), findsNothing);
      await expectFailure(ctx);
      await ctx.finish();
    });

    testWidgets('Try again works from there', (tester) async {
      final (ctx, held) = await open(tester);
      held.completeError(const ServerUnreachable(''));
      ctx.server.answers['GET $_path'] = const ServerUnreachable('');
      await ctx.settle();

      await ctx.press([select]);
      await expectFailure(ctx);
      ctx.server.answers['GET $_path'] = newPage(_all);
      await ctx.press([select]);

      expect(highlighted(tester), 'Film 1');
      await ctx.finish();
    });
  });

  testWidgets('someone else has their own', (tester) async {
    final (ctx, _) = await open(tester);
    expect(tabs(), hasLength(3));
    await ctx.services.accounts.signIn(
      Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Amy', token: 't2'),
      address: Uri.parse('http://server'),
    );
    await ctx.settle();
    expect(tabs(), isEmpty);

    ctx.server.answers['GET $_path'] = newPage([_all.last]);
    await ctx.settle();
    await ctx.finish();
  });

  testWidgets('a late answer brings nothing back of someone who has signed out', (tester) async {
    final (ctx, held) = await open(tester);
    await ctx.services.accounts.remove(ctx.session.account);
    await ctx.settle();

    held.complete(newPage(_all));
    await ctx.settle();

    expect(ctx.platform.store.read('s1/u1/libraries'), isNull);
    await ctx.finish();
  });
}
