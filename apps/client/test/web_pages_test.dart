import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'settings_in_hand.dart';

const _sites = {
  'ExternalUrls': [
    {'Name': 'IMDb', 'Url': 'https://www.imdb.com/title/tt1'},
    {'Name': 'TheMovieDb', 'Url': 'https://www.themoviedb.org/movie/1'},
    {'Name': 'Odd', 'Url': 'intent://something#Intent;end'},
    {'Name': 'Broken', 'Url': '::'},
  ],
};

void main() {
  Future<TestContext> open(
    WidgetTester tester, {
    bool isKeeper = false,
    bool isInHand = true,
    bool hasApps = true,
    Map<String, Object?> extra = const {},
  }) async {
    final film = newFilm(1, extra: extra);
    final ctx = TestContext(tester, {
      'GET /Items/m1': film,
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Zed',
        'Policy': {'IsAdministrator': isKeeper, 'EnableMediaPlayback': true},
      },
    });
    if (hasApps) {
      ctx.platform.otherApps = FakeApps();
    }
    await ctx.start(phone: isInHand ? phoneSize : null, edges: phoneEdges);
    return ctx;
  }

  Future<void> openMenu(TestContext ctx) async {
    openItem(ctx.tester.element(find.byType(HomeShell)), BaseItemDto(newFilm(1)));
    await ctx.settle();
    await ctx.tester.tap(find.text('More'));
    await ctx.settle();
  }

  Future<void> tap(TestContext ctx, String label) async {
    await ctx.tester.tap(find.text(label));
    await ctx.settle();
  }

  group('sites', () {
    testWidgets('that know a title are in its menu, and none that is no page', (tester) async {
      final ctx = await open(tester, extra: _sites);
      await openMenu(ctx);
      expect(find.text('IMDb, TheMovieDb'), findsOneWidget);

      await tap(ctx, 'On the internet');
      expect(ctx.choices, ['IMDb', 'TheMovieDb']);
      await tap(ctx, 'TheMovieDb');

      expect(ctx.platform.otherApps!.opened, [Uri.parse('https://www.themoviedb.org/movie/1')]);
      await ctx.finish();
    });

    testWidgets('are not asked about when there is one', (tester) async {
      final ctx = await open(
        tester,
        extra: const {
          'ExternalUrls': [
            {'Name': 'IMDb', 'Url': 'https://www.imdb.com/title/tt1'},
          ],
        },
      );
      await openMenu(ctx);

      await tap(ctx, 'On the internet');

      expect(ctx.platform.otherApps!.opened, [Uri.parse('https://www.imdb.com/title/tt1')]);
      await ctx.finish();
    });

    for (final (why, isInHand, hasApps, extra) in [
      ('nobody knows the title', true, true, const <String, Object?>{}),
      ('nothing opens a page', true, false, _sites),
      ('a TV has it', false, true, _sites),
    ]) {
      testWidgets('are not in the menu when $why', (tester) async {
        final ctx = await open(tester, isInHand: isInHand, hasApps: hasApps, extra: extra);
        await openMenu(ctx);

        expect(ctx.choices, contains('About the file'));
        expect(ctx.choices, isNot(contains('On the internet')));
        await ctx.finish();
      });
    }
  });

  group('the pages of the server', () {
    testWidgets('are open to whoever looks after it, for one title and for all else', (tester) async {
      final ctx = await open(tester, isKeeper: true);
      await openMenu(ctx);
      await tap(ctx, 'Edit in the browser');
      await ctx.back();
      ctx.session.places.add(Place.settings);
      await ctx.settle();
      await ctx.tapRow('Server');
      await ctx.tapRow('Look after this server');

      expect(ctx.platform.otherApps!.opened.map((page) => '$page'), [
        'http://server/web/#/metadata?id=m1',
        'http://server/web/#/dashboard',
      ]);
      await ctx.finish();
    });

    testWidgets('are not spoken of to anybody else', (tester) async {
      final ctx = await open(tester);
      await openMenu(ctx);
      expect(ctx.choices, isNot(contains('Edit in the browser')));
      await ctx.back();
      await ctx.back();
      ctx.session.places.add(Place.settings);
      await ctx.settle();
      await ctx.tapRow('Server');

      expect(ctx.rows, contains('Add another address'));
      expect(ctx.rows, isNot(contains('Look after this server')));
      await ctx.finish();
    });
  });
}
