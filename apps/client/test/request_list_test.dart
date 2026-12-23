import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/components/row_list.dart';
import 'package:client/screens/home_view.dart';
import 'package:client/screens/requests/discover_view.dart';
import 'package:client/screens/requests/outside_screen.dart';
import 'package:client/screens/requests/request_list_screen.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'discover_server.dart';
import 'harness.dart';
import 'home_view_test.dart' show highlighted;
import 'seerr_server.dart';

const _all = 'GET /api/v1/request';

extension on TestContext {
  Iterable<PictureRow> get _rows => tester.widgetList<PictureRow>(find.byType(PictureRow));

  /// The lines, from the top.
  List<String> get lines => [for (final row in _rows) row.isLoading ? '...' : row.title];

  /// The line that has the remote.
  String? get line => _rows.where((row) => row.isFocused).map((row) => row.title).firstOrNull;

  /// Above the lines. Empty without a choice.
  List<String> get tabs => [
    for (final row in tester.widgetList<ButtonRow>(find.byType(ButtonRow)))
      for (final RowAction(:label, :count) in row.actions) count > 0 ? '$label $count' : label,
  ];
}

/// From the home screen to the list of requests, past the end of the first row of Discover, which has [cards].
Future<TestContext> _openList(
  WidgetTester tester,
  DiscoverServer server, {
  required int cards,
  Map<String, Object?> answers = const {},
}) async {
  final ctx = await openDiscover(tester, server, answers: answers);
  await ctx.press([for (var i = 0; i < cards; i++) right, select]);
  expect(find.byType(RequestListScreen), findsOneWidget);
  return ctx;
}

void main() {
  testWidgets('has what waits, everything, and their own for whoever decides', (tester) async {
    final ctx = await _openList(
      tester,
      DiscoverServer([
        Wish(1),
        Wish(2, askerId: 3, seasons: [1, 2, 4], is4k: true),
        Wish(3, status: 3),
        Wish(4, askerId: 1, status: 5),
      ]),
      cards: 2,
    );

    expect(ctx.tabs, ['Waiting 2', 'All', 'Yours']);
    expect((ctx.lines.join(', '), ctx.line), ('Wish 1, Serial 2', 'Wish 1'));
    expect(find.text('Seasons 1–2, 4 · In 4K'), findsOneWidget);
    expect(find.text('Waiting for approval'), findsNWidgets(2));
    expect(find.text('Requested by Ann 3, on 30 December 2014'), findsOneWidget);
    await ctx.shoot('request-list');

    await ctx.press([up, right]);
    expect(ctx.lines, ['Wish 1', 'Serial 2', 'Wish 3', 'Wish 4']);
    expect(find.text('Declined'), findsOneWidget);
    expect(find.text('Requested by Zed, on 30 December 2014'), findsOneWidget);

    await ctx.press([right]);
    expect(ctx.lines, ['Wish 4']);
    expect(find.text('Arrived'), findsOneWidget);
    expect(find.text('Requested on 30 December 2014'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('starts with everything they asked for when it is opened from there', (tester) async {
    final ctx = await _openList(
      tester,
      DiscoverServer([Wish(1, askerId: 1), Wish(2, status: 2)], permissions: 32 | 16384),
      cards: 1,
    );

    expect(ctx.tabs, ['All', 'Yours']);
    expect(ctx.line, 'Wish 1');
    expect(find.text('Requested on 30 December 2014'), findsOneWidget);

    await ctx.press([up, left]);
    expect(ctx.lines, ['Wish 1', 'Wish 2']);
    expect(find.text('Requested by Ann 2, on 30 December 2014'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('has nothing of others for someone who only asks', (tester) async {
    final ctx = await _openList(
      tester,
      DiscoverServer([Wish(1, askerId: 1), Wish(2), Wish(3, askerId: 1, status: 3)], permissions: 32),
      cards: 2,
    );

    expect(ctx.tabs, isEmpty);
    expect(find.text('Your requests'), findsOneWidget);
    expect(ctx.lines, ['Wish 1', 'Wish 3']);
    expect(ctx.askedSeerr, isNot(contains('GET /request')));

    await ctx.press([select]);
    expect(find.byType(OutsideScreen), findsOneWidget);
    await ctx.back();
    expect(ctx.line, 'Wish 1');
    await ctx.finish();
  });

  testWidgets('says that they asked for nothing', (tester) async {
    final ctx = await _openList(tester, DiscoverServer([Wish(1)]), cards: 1);

    await ctx.press([up, right, right]);

    expect(find.text("You haven't requested anything yet"), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('is there at once from the row, however long the next answer takes', (tester) async {
    final server = DiscoverServer([Wish(1), Wish(2)]);
    final ctx = await openDiscover(tester, server);
    final held = Completer<Object?>();
    ctx.server.answers[_all] = held;

    await ctx.press([right, right, select]);
    expect((ctx.lines.join(', '), ctx.line), ('Wish 1, Wish 2', 'Wish 1'));

    await ctx.press([down]);
    server.wishes.insert(0, Wish(0));
    ctx.server.answers.addAll(server.answers);
    held.complete({
      'pageInfo': {'results': 3},
      'results': [for (final wish in server.wishes) wish.answer],
    });
    await ctx.settle();
    expect(ctx.lines, ['Wish 0', 'Wish 1', 'Wish 2']);
    expect(ctx.line, 'Wish 2', reason: 'the highlight stays on its request');
    await ctx.finish();
  });

  testWidgets('holds the place of names that are on their way', (tester) async {
    final held = Completer<Object?>();
    final server = DiscoverServer([Wish(1), Wish(2, status: 2)]);
    final ctx = await _openList(tester, server, cards: 1, answers: {'GET /api/v1/movie/2': held});

    await ctx.press([up, right, down]);
    expect(ctx.lines, ['Wish 1', '...']);
    expect(find.text('Approved'), findsOneWidget);

    held.complete(server.wishes.last.title);
    await ctx.settle();
    expect(ctx.lines, ['Wish 1', 'Wish 2']);
    await ctx.finish();
  });

  testWidgets('asks again for a name that could not be had when someone gets there', (tester) async {
    final server = DiscoverServer([Wish(1), Wish(2, status: 2)]);
    final ctx = await _openList(tester, server, cards: 1, answers: {'GET /api/v1/movie/2': 500});
    await ctx.press([up, right, down]);
    expect(ctx.lines, ['Wish 1', 'Unknown title']);

    ctx.server.answers['GET /api/v1/movie/2'] = server.wishes.last.title;
    await ctx.press([down]);

    expect(ctx.line, 'Wish 2');
    await ctx.finish();
  });

  group('of ninety', () {
    /// Their names, each held back until the test hands it out.
    final names = <int, Completer<Object?>>{};
    List<int> asked(TestContext ctx) => [
      for (final path in ctx.askedSeerr)
        if (path.startsWith('GET /movie/')) int.parse(path.split('/').last),
    ];

    Future<TestContext> openLong(WidgetTester tester) async {
      final wishes = [for (var number = 1; number <= 90; number++) Wish(number, askerId: 1)];
      names.addAll({for (final wish in wishes) wish.number: Completer()});
      final ctx = await startWith(
        tester,
        DiscoverServer(wishes, permissions: 32),
        answers: {for (final MapEntry(:key, :value) in names.entries) 'GET /api/v1/movie/$key': value},
      );
      openRequests(tester.element(find.byType(HomeView)), filter: RequestFilter.own);
      await ctx.settle();
      return ctx;
    }

    testWidgets('has the name under the remote next, however far someone went', (tester) async {
      final ctx = await openLong(tester);

      await ctx.press([for (var i = 0; i < 60; i++) down]);
      expect(ctx.line, '', reason: 'nothing has come yet');
      var answers = 0;
      while (ctx.line == '') {
        names[asked(ctx)[answers++]]!.complete({'title': 'A name', 'id': 1});
        await ctx.settle();
      }

      expect(answers, lessThanOrEqualTo(titlesAtOnce + 1));
      await ctx.finish();
    });

    testWidgets('asks for no more names once it is closed', (tester) async {
      final ctx = await openLong(tester);

      await ctx.back();
      final before = asked(ctx);
      for (final number in before) {
        names[number]!.complete({'title': 'A name', 'id': number});
      }
      await ctx.settle();

      expect(asked(ctx), before);
      await ctx.finish();
    });
  });

  group('deciding', () {
    testWidgets('goes on to the next until nothing waits', (tester) async {
      final ctx = await _openList(tester, DiscoverServer([Wish(1), Wish(2), Wish(3)]), cards: 3);

      await ctx.press([down, select]);
      expect(find.text('Ann 2 would like this. Requested on 30 December 2014.'), findsOneWidget);
      await ctx.press([select]);
      expect(ctx.askedSeerr, contains('POST /request/98/approve'));
      expect((ctx.tabs.first, ctx.lines.join(', '), ctx.line), ('Waiting 2', 'Wish 1, Wish 3', 'Wish 3'));

      await ctx.press([select, right, select]);
      expect(ctx.askedSeerr, contains('POST /request/97/decline'));
      expect((ctx.tabs.first, ctx.line), ('Waiting 1', 'Wish 1'));

      await ctx.press([select, select]);
      expect(ctx.tabs.first, 'Waiting');
      expect(find.text('Nothing is waiting'), findsOneWidget);

      await ctx.back();
      expect(find.byType(DiscoverView), findsOneWidget);
      expect(highlighted(tester), 'Outside 500');
      await ctx.finish();
    });

    testWidgets('goes on at once, and shows what became of it among all of them', (tester) async {
      final ctx = await _openList(tester, DiscoverServer([Wish(1), Wish(2)]), cards: 2);
      await ctx.press([up, right, down]);
      final held = Completer<Object?>();
      ctx.server.answers[_all] = held;

      await ctx.press([select, select]);
      expect((ctx.lines.join(', '), ctx.line), ('Wish 1, Wish 2', 'Wish 1'));
      expect(find.descendant(of: find.byType(PictureRow), matching: find.text('Approved')), findsOneWidget);

      await ctx.press([up, left]);
      expect(ctx.lines, ['Wish 2']);
      held.complete(null);
      await ctx.finish();
    });

    testWidgets('is asked about a new season of a series that is complete', (tester) async {
      final ctx = await _openList(
        tester,
        DiscoverServer([
          Wish(1, seasons: [5], mediaStatus: 5),
        ]),
        cards: 1,
      );
      expect(find.text('Waiting for approval'), findsOneWidget);

      await ctx.press([select]);

      expect(find.text('Ann 2 would like Season 5. Requested on 30 December 2014.'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says when someone else was quicker, and goes on as well', (tester) async {
      final server = DiscoverServer([Wish(1), Wish(2)]);
      final ctx = await _openList(tester, server, cards: 2);
      server
        ..refusal = const ApiResponse(409, {'message': 'Request is already approved.'})
        ..wishes.first.status = 2;

      await ctx.press([select, select]);

      expect(find.text('Someone has already decided this'), findsOneWidget);
      expect((ctx.tabs.first, ctx.line), ('Waiting 1', 'Wish 2'));
      await ctx.finish();
    });
  });

  testWidgets('has the menu of a title, which takes a request back', (tester) async {
    final ctx = await _openList(
      tester,
      DiscoverServer([Wish(1, askerId: 1), Wish(2, askerId: 1)], permissions: 32),
      cards: 2,
    );

    await ctx.hold(select);
    expect(ctx.choices, ['Details', 'Take back']);
    await ctx.choose('Take back');
    await ctx.press([right, select]);

    expect(ctx.askedSeerr, contains('DELETE /request/99'));
    expect((ctx.lines.join(', '), ctx.line), ('Wish 2', 'Wish 2'));
    await ctx.finish();
  });

  testWidgets('comes by itself once the service is back', (tester) async {
    final server = DiscoverServer([Wish(1), Wish(2, status: 2)]);
    final ctx = await _openList(tester, server, cards: 1);
    ctx.server.answers[_all] = const ServerUnreachable('silent');

    await ctx.press([up, right, down]);
    expect(find.text("Can't reach the service for requests"), findsOneWidget);
    expect(ctx.isHighlighted('Try again'), isTrue);

    ctx.server.answers[_all] = server.answers[_all];
    await ctx.settle(retryDelay * 2);
    expect((ctx.lines.join(', '), ctx.line), ('Wish 1, Wish 2', 'Wish 1'));
    await ctx.finish();
  });

  testWidgets('leads someone who was signed out to signing in, and is there afterwards', (tester) async {
    final server = DiscoverServer([Wish(1)]);
    final ctx = await _openList(tester, server, cards: 1);
    const signedOut = ApiResponse(403, {'status': 403, 'error': 'Not signed in'});
    ctx.server.answers.addAll({
      _all: signedOut,
      'GET /QuickConnect/Enabled': false,
      'GET /api/v1/auth/me': signedOut,
      'POST /api/v1/auth/jellyfin': ApiResponse(200, newSeerrPerson(permissions: 2), null, const {
        'connect.sid': 'next',
      }),
    });

    await ctx.press([up, right, down]);
    expect(find.text('Sign in again under Settings, Requests'), findsOneWidget);

    ctx.server.answers.addAll({_all: server.answers[_all], 'GET /api/v1/auth/me': newSeerrPerson(permissions: 2)});
    await ctx.press([right, select]);
    await ctx.press([select]);
    await ctx.enter('right');
    await ctx.back();
    expect(ctx.line, 'Wish 1');
    await ctx.finish();
  });

  testWidgets('goes with an age limit', (tester) async {
    final ctx = await _openList(tester, DiscoverServer([Wish(1)]), cards: 1);

    ctx.session.profile.user.value = UserDto.of(
      id: 'u1',
      name: 'Zed',
      policy: const UserPolicy({'MaxParentalRating': 9}),
    );
    await ctx.settle();

    expect(find.byType(RequestListScreen), findsNothing);
    await ctx.finish();
  });
}
