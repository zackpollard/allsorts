import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/requests/outside_list.dart';
import 'package:client/screens/settings/requests_page.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted, titles;
import 'seerr_server.dart';

const _search = 'GET /api/v1/search';

/// From A to the end of its row, and on to what is beside the keyboard.
const _toResults = [right, right, right, right, right, right];

Map<String, Object?> _newCard(int number, {int? status, String type = 'movie'}) => {
  'id': number,
  'mediaType': type,
  type == 'movie' ? 'title' : 'name': 'Outside $number',
  type == 'movie' ? 'releaseDate' : 'firstAirDate': '2026-03-01',
  if (status != null) 'mediaInfo': {'mediaType': type, 'tmdbId': number, 'status': status},
};

Map<String, Object?> _newCards(Iterable<Map<String, Object?>> cards, {int pages = 1}) => {
  'totalPages': pages,
  'results': [...cards],
};

/// Our server finds [found] for everything, and a person for nothing.
Map<String, Object?> _newAnswers({List<Map<String, Object?>> found = const [], Object? outside}) => {
  ...newSeerrAnswers(),
  'GET /Items': newPage(found),
  'GET /Persons': newPage(const []),
  'GET /Studios': newPage(const []),
  _search: outside ?? _newCards([_newCard(11), _newCard(12, status: 2, type: 'tv')]),
};

void main() {
  /// Signed in on both, on the page of the search, with an A typed.
  Future<TestContext> search(WidgetTester tester, Map<String, Object?> answers, {bool isConnected = true}) async {
    final ctx = TestContext(tester, answers);
    if (isConnected) {
      await ctx.connectSeerr();
    }
    await ctx.start();
    await ctx.press([up, left, select]);
    await ctx.press([select]);
    return ctx;
  }

  testWidgets('what the library has is there first, and below it what it lacks', (tester) async {
    final held = Completer<Object?>();
    final ctx = await search(tester, _newAnswers(found: [newFilm(1)], outside: held));

    expect(titles(tester), ['Films', 'Not in your library']);
    expect(find.text('Film 1'), findsWidgets);
    expect(find.byType(EmptyCard), findsWidgets);
    await ctx.shoot('search-looking');

    held.complete(_newCards([_newCard(11), _newCard(12, status: 2, type: 'tv')]));
    await ctx.settle();

    expect(find.byType(EmptyCard), findsNothing);
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('Requested · 2026'), findsOneWidget);
    await ctx.press([..._toResults, down]);
    expect(highlighted(tester), 'Outside 11');
    await ctx.shoot('search-found');
    await ctx.finish();
  });

  testWidgets('without anything elsewhere there is no row for it', (tester) async {
    final ctx = await search(tester, _newAnswers(outside: _newCards(const [])));

    expect(titles(tester), isEmpty);
    expect(find.text('Nothing found for "a"'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('someone who is not connected finds no row, and nobody is asked', (tester) async {
    final ctx = await search(tester, _newAnswers(found: [newFilm(1)]), isConnected: false);

    expect(titles(tester), ['Films']);
    expect(ctx.askedSeerr, isEmpty);
    await ctx.finish();
  });

  testWidgets('the row comes when they connect, and goes with a limit', (tester) async {
    final ctx = await search(tester, _newAnswers(found: [newFilm(1)]), isConnected: false);

    await ctx.session.seerr.connect(Uri.parse(seerrAddress));
    await ctx.settle();
    expect(titles(tester), ['Films', 'Not in your library']);

    ctx.session.profile.user.value = UserDto.of(
      id: 'u1',
      name: 'Zed',
      policy: const UserPolicy({'MaxParentalRating': 9}),
    );
    await ctx.settle();
    expect(titles(tester), ['Films']);
    await ctx.finish();
  });

  testWidgets('says that the service is away, and asks again on OK', (tester) async {
    final ctx = await search(tester, _newAnswers(found: [newFilm(1)], outside: const ServerUnreachable('silent')));
    expect(find.textContaining("Can't reach the service for requests", findRichText: true), findsOneWidget);
    await ctx.press([..._toResults, down]);
    await ctx.shoot('search-away');
    ctx.server.answers[_search] = _newCards([_newCard(11)]);

    await ctx.press([select]);

    expect(highlighted(tester), 'Outside 11');
    await ctx.finish();
  });

  testWidgets('someone who has to sign in again gets there with OK', (tester) async {
    final ctx = await search(tester, {
      ..._newAnswers(found: [newFilm(1)]),
      'GET /QuickConnect/Enabled': false,
      'GET /api/v1/auth/me': const ApiResponse(403, {'status': 403, 'error': 'Not signed in'}),
      'POST /api/v1/auth/jellyfin': ApiResponse(200, newSeerrPerson(), null, const {'connect.sid': 'next'}),
    });
    expect(ctx.session.seerr.state.value, SeerrState.signedOut);
    expect(find.textContaining('Sign in again under Settings', findRichText: true), findsOneWidget);
    ctx.server.answers['GET /api/v1/auth/me'] = newSeerrPerson();

    await ctx.press([..._toResults, down, select]);
    expect(find.byType(RequestsPage), findsOneWidget);
    await ctx.press([select]);
    await ctx.enter('right');
    await ctx.back();

    expect(highlighted(tester), 'Outside 11');
    await ctx.finish();
  });

  testWidgets('with our own server away nothing is called missing', (tester) async {
    const silent = ServerUnreachable('silent');
    final ctx = await search(tester, {
      ..._newAnswers(),
      'GET /Items': silent,
      'GET /Persons': silent,
      'GET /Studios': silent,
    });

    expect(find.text("Can't reach your server"), findsOneWidget);
    expect(titles(tester), isEmpty);
    expect(ctx.askedSeerr, isNot(contains('GET /search')));

    ctx.server.answers.addAll(_newAnswers(found: [newFilm(1)]));
    await ctx.press([..._toResults, select]);

    expect(titles(tester), ['Films', 'Not in your library']);
    await ctx.finish();
  });

  testWidgets('shows all of them as a page', (tester) async {
    final ctx = await search(
      tester,
      _newAnswers(
        outside: (ApiRequest request) {
          final page = int.parse(request.uri.queryParameters['page']!);
          return _newCards([for (var i = page * 100; i < page * 100 + 20; i++) _newCard(i)], pages: 3);
        },
      ),
    );
    await ctx.press([..._toResults, for (var i = 0; i < shelfLimit; i++) right]);
    await ctx.press([select]);

    expect(find.byType(OutsideListScreen), findsOneWidget);
    expect(find.text('Not in your library'), findsOneWidget);
    expect(find.text('Outside 100'), findsWidgets);
    await ctx.press([down, down, down, down]);
    await ctx.shoot('outside-list');
    expect(find.text('Outside 215'), findsWidgets);
    await ctx.back();
    expect(find.byType(OutsideListScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('a genre from outside opens everything of it', (tester) async {
    final ctx = TestContext(tester, {
      ..._newAnswers(),
      'GET /api/v1/discover/movies/genre/28': _newCards([_newCard(11, status: 3)]),
    });
    await ctx.connectSeerr();
    await ctx.start();

    openItem(
      tester.element(find.byType(HomeShell)),
      BaseItemDto.of(id: outsideId(OutsideKind.filmGenre, 28), type: BaseItemKind.genre, name: 'Action'),
    );
    await ctx.settle();

    expect(find.text('Action'), findsOneWidget);
    expect(find.text('Requested · 2026'), findsOneWidget);
    await ctx.finish();
  });

  group('the row in Settings', () {
    for (final (name, isConnected, policy, detail) in [
      ('for someone without it', false, const <String, Object?>{}, "For what your server doesn't have. Needs Seerr"),
      ('for someone who has it', true, const <String, Object?>{}, 'On, as Zed'),
      ('for someone with an age limit', true, const {'MaxParentalRating': 9}, 'Not for people with an age limit'),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = TestContext(tester, newSeerrAnswers(policy: policy));
        if (isConnected) {
          await ctx.connectSeerr();
        }
        await ctx.start();
        await ctx.press([up, for (var i = 0; i < 12; i++) right, down]);

        expect(find.text('Requests'), findsOneWidget);
        expect(find.text(detail), findsOneWidget);
        // The bar has to know whether something waits for them.
        final isOn = isConnected && policy.isEmpty;
        expect(ctx.askedSeerr.where((call) => call != 'POST /auth/logout'), isOn ? isNotEmpty : isEmpty);
        await ctx.finish();
      });
    }

    testWidgets('leads to the page', (tester) async {
      final ctx = TestContext(tester, newSeerrAnswers());
      await ctx.start();

      await ctx.openSettings('Requests');
      expect(find.byType(RequestsPage), findsOneWidget);
      await ctx.press([select]);
      await ctx.back();

      expect(find.text('On, as Zed'), findsOneWidget);
      expect(ctx.isHighlighted('Requests'), isTrue);
      await ctx.finish();
    });
  });
}
