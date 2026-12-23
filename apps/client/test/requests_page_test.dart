import 'dart:async';

import 'package:client/components/outside_gate.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/settings/requests_page.dart';
import 'package:client/screens/settings/settings_page.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'seerr_server.dart';

const _public = 'GET /api/v1/settings/public';
const _elsewhere = 'http://films.example.org:5055';
const _where = "You'll find it as Discover in the bar at the top, and at the end of every search.";

/// The service, but only at [host].
Object? Function(ApiRequest) _onlyAt(String host) =>
    (request) => request.uri.host == host && request.uri.isScheme('http')
    ? newSeerrAnswers()[_public]
    : throw const ServerUnreachable('silent');

extension on TestContext {
  Future<void> open() async {
    openRequestsPage(tester.element(find.byType(HomeShell)));
    await settle();
  }

  /// What the page says above its rows.
  String? get text => tester.widget<SettingsPage>(find.byType(SettingsPage)).text;

  Future<void> addPerson() => services.accounts.signIn(
    Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Amy', token: 't2'),
    address: Uri.parse('http://server'),
  );
}

void main() {
  testWidgets('finds it on the server, and connects without a word', (tester) async {
    final ctx = TestContext(tester, newSeerrAnswers());
    await ctx.start();

    await ctx.open();

    expect(ctx.text, startsWith('Ask for films and series'));
    expect(ctx.isHighlighted('Seerr'), isTrue);
    expect(find.text('server:5055'), findsOneWidget);
    await ctx.shoot('requests-found');

    await ctx.press([select]);

    expect(ctx.text, 'Connected as Zed, at server:5055.\n$_where');
    expect(ctx.isHighlighted('Open Discover'), isTrue);
    expect(ctx.services.requestsStore.cookieOf('s1/u1', url: Uri.parse(seerrAddress)), 'session');
    await ctx.finish();
  });

  testWidgets('asks for the address when it is nowhere near', (tester) async {
    final ctx = TestContext(tester, {...newSeerrAnswers(), _public: _onlyAt('films.example.org')});
    await ctx.start();
    await ctx.open();
    expect(find.text('Not found on your server'), findsOneWidget);
    expect(ctx.isHighlighted('Enter an address'), isTrue);

    await ctx.press([select]);
    await ctx.enter('nowhere');
    expect(find.text('Nothing answered at that address'), findsOneWidget);
    expect(find.text('nowhere'), findsOneWidget);
    await ctx.back();
    await ctx.press([select]);
    // Still what was typed, to go on from.
    expect(find.text('nowhere'), findsOneWidget);
    for (var i = 0; i < 'nowhere'.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    }
    await ctx.enter('films.example.org');

    expect(ctx.text, 'Connected as Zed, at films.example.org:5055.\n$_where');
    expect('${ctx.session.seerr.address}', _elsewhere);
    await ctx.finish();
  });

  for (final (name, answers, detail) in [
    ('is off', {'GET /QuickConnect/Enabled': false}, 'Quick Connect is turned off, so this needs'),
    ('is not known there', {'POST /api/v1/auth/jellyfin/quickconnect/initiate': 404}, 'This one is older and needs'),
  ]) {
    testWidgets('asks for the password when Quick Connect $name', (tester) async {
      final tried = <Object?>[];
      final ctx = TestContext(tester, {
        ...newSeerrAnswers(),
        ...answers,
        'POST /api/v1/auth/jellyfin': (ApiRequest request) {
          tried.add(request.body);
          return tried.length == 1
              ? const ApiResponse(401, {'message': 'Unauthorized'})
              : ApiResponse(200, newSeerrPerson(), null, const {'connect.sid': 'session'});
        },
      });
      await ctx.start();
      await ctx.open();

      await ctx.press([select]);
      expect(find.text('Password for Zed'), findsOneWidget);
      expect(find.text('$detail your Jellyfin password once. Leave it empty if you have none.'), findsOneWidget);
      await ctx.enter('wrong');
      expect(find.text("That wasn't your password. Try once more."), findsOneWidget);
      expect(ctx.isHighlighted('Seerr'), isTrue);

      await ctx.press([select]);
      await ctx.enter('right');

      expect(tried.last, containsPair('password', 'right'));
      expect(ctx.text, startsWith('Connected as Zed'));
      expect(ctx.platform.store.read('s1/u1/requests'), isNot(contains('right')));
      await ctx.finish();
    });
  }

  testWidgets('says why it did not work, and stays where it was', (tester) async {
    final ctx = TestContext(tester, {
      ...newSeerrAnswers(),
      'POST /api/v1/auth/jellyfin/quickconnect/authenticate': const ApiResponse(403, {'message': 'Access denied.'}),
    });
    await ctx.start();
    await ctx.open();

    await ctx.press([select]);

    expect(find.text("You don't have an account there yet. Whoever runs your server can add you"), findsOneWidget);
    expect(ctx.isHighlighted('Seerr'), isTrue);
    expect(ctx.session.seerr.state.value, SeerrState.off);
    await ctx.finish();
  });

  testWidgets('Back ends the wait, and the page shows it all the same once it has worked', (tester) async {
    final answer = Completer<Object?>();
    final ctx = TestContext(tester, {...newSeerrAnswers(), 'POST /api/v1/auth/jellyfin/quickconnect/initiate': answer});
    await ctx.start();
    await ctx.open();

    await ctx.press([select]);
    expect(find.text('Connecting'), findsOneWidget);
    await ctx.back();
    expect(find.text('Connecting'), findsNothing);
    expect(ctx.isHighlighted('Seerr'), isTrue);

    answer.complete({'code': '123456', 'secret': 'made up'});
    await ctx.settle();

    expect(ctx.text, startsWith('Connected as Zed'));
    await ctx.finish();
  });

  group('once connected', () {
    Future<TestContext> start(
      WidgetTester tester, {
      int permissions = 32,
      Map<String, Object?> answers = const {},
      bool hasOthers = false,
    }) async {
      final ctx = TestContext(tester, {...newSeerrAnswers(permissions: permissions), ...answers});
      await ctx.connectSeerr();
      if (hasOthers) {
        await ctx.addPerson();
      }
      await ctx.start();
      await ctx.open();
      return ctx;
    }

    testWidgets('says how many requests are left', (tester) async {
      final ctx = await start(
        tester,
        answers: {
          'GET /api/v1/user/1/quota': {
            'movie': {'limit': 5, 'used': 2, 'days': 7},
            'tv': {'limit': 1, 'used': 0},
          },
        },
      );

      expect(ctx.text?.split('\n').skip(2), ['3 of 5 film requests left, counted over 7 days.', '1 of 1 season left.']);
      await ctx.shoot('requests-limits');
      await ctx.finish();
    });

    testWidgets('says that someone can only look', (tester) async {
      final ctx = await start(tester, permissions: 0);

      expect(
        ctx.text?.split('\n').last,
        'You can look around, but not request. Whoever runs your server can change that.',
      );
      await ctx.finish();
    });

    for (final (permissions, isTold) in [(2, true), (32, false)]) {
      testWidgets('someone with rights $permissions hears of pictures from outside: $isTold', (tester) async {
        final ctx = await start(
          tester,
          permissions: permissions,
          answers: {'GET /imageproxy/tmdb/t/p/w185/a.jpg': 404},
        );

        expect(ctx.text?.contains('Pictures come from the internet'), isTold);
        await ctx.finish();
      });
    }

    testWidgets('someone can leave before it has turned out to be away', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await start(tester, answers: {_public: answer});

      await ctx.back();
      answer.completeError(const ServerUnreachable('silent'));
      await ctx.settle();

      expect(find.byType(RequestsPage), findsNothing);
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });

    testWidgets('says that it is away, tries again, and takes another address', (tester) async {
      final ctx = await start(tester, answers: {_public: const ServerUnreachable('silent')});

      expect(ctx.text, "Connected as Zed, at server:5055.\nCan't reach the service for requests.");
      expect(ctx.isHighlighted('Try again'), isTrue);
      await ctx.shoot('requests-away');

      await ctx.press([select]);
      expect(ctx.text, endsWith("Can't reach the service for requests."));

      ctx.server.answers[_public] = _onlyAt('films.example.org');
      await ctx.choose('Enter an address');
      expect(find.text(seerrAddress), findsOneWidget);
      for (var i = 0; i < seerrAddress.length; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      }
      await ctx.enter('films.example.org');

      expect(ctx.text, 'Connected as Zed, at films.example.org:5055.\n$_where');
      expect(ctx.isHighlighted('Open Discover'), isTrue);
      await ctx.finish();
    });

    testWidgets('leaving asks first, and forgets the address when nobody else is here', (tester) async {
      final ctx = await start(tester);
      await ctx.choose('Disconnect');
      expect(find.text('Disconnect requests?'), findsOneWidget);
      expect(find.text('For everyone on this TV'), findsNothing);
      await ctx.press([select]);
      expect(ctx.session.seerr.state.value, SeerrState.on, reason: 'The first answer is Keep');

      await ctx.press([select, right, select]);

      expect(ctx.session.seerr.address, isNull);
      expect(ctx.askedSeerr, contains('POST /auth/logout'));
      expect(ctx.isHighlighted('Seerr'), isTrue);
      await ctx.finish();
    });

    testWidgets('one of several leaves alone', (tester) async {
      final ctx = await start(tester, hasOthers: true);
      await ctx.press([down, select, right]);
      expect(ctx.isHighlighted('Only for Zed'), isTrue);
      await ctx.shoot('requests-leaving');

      await ctx.press([select]);

      expect(ctx.session.seerr.state.value, SeerrState.off);
      expect('${ctx.session.seerr.address}', seerrAddress);
      expect(ctx.isHighlighted('Connect as Zed'), isTrue);
      await ctx.finish();
    });

    testWidgets('or everyone does', (tester) async {
      final ctx = await start(tester, hasOthers: true);

      await ctx.press([down, select, right, right, select]);

      expect(ctx.session.seerr.address, isNull);
      expect(ctx.isHighlighted('Seerr'), isTrue);
      await ctx.finish();
    });

    testWidgets('someone whose session has ended signs in again', (tester) async {
      final ctx = await start(
        tester,
        answers: {
          'GET /QuickConnect/Enabled': false,
          'GET /api/v1/auth/me': const ApiResponse(403, {'status': 403, 'error': 'Not signed in'}),
          'POST /api/v1/auth/jellyfin': ApiResponse(200, newSeerrPerson(), null, const {'connect.sid': 'next'}),
        },
      );
      expect(ctx.session.seerr.state.value, SeerrState.signedOut);
      expect(ctx.isHighlighted('Sign in again'), isTrue);

      ctx.server.answers['GET /api/v1/auth/me'] = newSeerrPerson();
      await ctx.press([select]);
      await ctx.enter('right');

      expect(ctx.text, 'Connected as Zed, at server:5055.\n$_where');
      await ctx.finish();
    });

    testWidgets('a limit that comes later closes the page', (tester) async {
      final ctx = await start(tester);

      ctx.session.profile.user.value = UserDto.of(
        id: 'u1',
        name: 'Zed',
        policy: const UserPolicy({'MaxParentalRating': 9}),
      );
      await ctx.settle();

      expect(find.byType(RequestsPage), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('people with an age limit only hear why not', (tester) async {
    final ctx = TestContext(tester, newSeerrAnswers(policy: const {'MaxParentalRating': 9}));
    await ctx.start();

    await ctx.open();

    expect(find.byType(RequestsPage), findsNothing);
    expect(find.text('Not for people with an age limit'), findsOneWidget);
    await ctx.press([select]);
    expect(find.text('Not for people with an age limit'), findsNothing);
    expect(ctx.askedSeerr, isEmpty);
    await ctx.finish();
  });

  group('a page of what is outside', () {
    Future<TestContext> start(WidgetTester tester) async {
      final ctx = TestContext(tester, newSeerrAnswers());
      await ctx.connectSeerr();
      await ctx.start();
      return ctx;
    }

    void push(TestContext ctx, Widget page) => unawaited(
      ctx.tester
          .state<NavigatorState>(find.byType(Navigator).last)
          .push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => page)),
    );

    testWidgets('closes when nobody may see it any more, also behind another', (tester) async {
      final ctx = await start(tester);
      push(ctx, const OutsideGate(child: Text('outside')));
      await ctx.settle();
      push(ctx, const Text('ours'));
      await ctx.settle();

      await ctx.session.seerr.disconnect();
      await ctx.settle();
      expect(find.text('ours'), findsOneWidget);
      await ctx.back();

      expect(find.text('outside'), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('does not open for someone who is not connected', (tester) async {
      final ctx = await start(tester);
      await ctx.session.seerr.disconnect();

      push(ctx, const OutsideGate(child: Text('outside')));
      await ctx.settle();

      expect(find.text('outside'), findsNothing);
      await ctx.finish();
    });
  });
}
