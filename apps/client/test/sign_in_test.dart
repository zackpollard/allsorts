import 'dart:async';

import 'package:client/screens/connect_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/screens/sign_in_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'test_mouse.dart';

const _silence = ServerUnreachable('');
const _moved = DiscoveredServer(id: 's1', name: 'Home', address: 'http://10.0.0.9:8096');

Map<String, Object?> _newInfo({String id = 's1', String name = 'Home'}) => {
  'Id': id,
  'ServerName': name,
  'Version': '12.4.0',
  'StartupWizardCompleted': true,
};

Map<String, Object?> _newSession(String token) => {
  'User': {'Id': 'u1', 'Name': 'Zed'},
  'AccessToken': token,
};

/// Answers for one address only.
Object? Function(ApiRequest) _onlyAt(String host, Object? answer) =>
    (request) => request.uri.host == host ? answer : throw _silence;

/// Zed is at the door, because the server ended the sign-in.
Future<TestContext> _startSignedOut(
  WidgetTester tester,
  Map<String, Object?> answers, {
  List<DiscoveredServer> nearby = const [],
}) async {
  final ctx = TestContext(tester, {
    'GET /System/Info/Public': _newInfo(),
    'GET /QuickConnect/Enabled': false,
    ...answers,
  }, nearby: nearby);
  await ctx.start();
  await ctx.services.accounts.expire('t1');
  await ctx.settle();
  expect(find.byType(PeopleScreen), findsOneWidget);
  return ctx;
}

void main() {
  group('someone the server has signed out', () {
    testWidgets('comes first and is let in with a password', (tester) async {
      final ctx = await _startSignedOut(tester, {
        'GET /Users/Public': [
          {'Id': 'u2', 'Name': 'Amy'},
        ],
        'POST /Users/AuthenticateByName': _newSession('t2'),
      });
      await ctx.shoot('signed_out');

      await ctx.press([select]);
      expect(find.byType(SignInScreen), findsOneWidget);
      await ctx.press([select]);
      expect(find.text('Password for Zed'), findsOneWidget);
      await ctx.enter('pw');

      expect(ctx.services.accounts.active.value?.token, 't2');
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is told when the account may not sign in now', (tester) async {
      final ctx = await _startSignedOut(tester, {'POST /Users/AuthenticateByName': 403});

      await ctx.press([select, select]);
      await ctx.enter('pw');

      expect(find.textContaining("can't sign in right now"), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('can go on where another server took over the address', (tester) async {
      final ctx = await _startSignedOut(tester, {
        'GET /System/Info/Public': _onlyAt('server', _newInfo(id: 's2', name: 'Cabin')),
      });
      ctx.services.accounts.addressesOf('s1')!.add(Uri.parse('https://films.example.org'));

      await ctx.press([select]);
      expect(find.text('http://server belongs to Cabin now, not to Home.'), findsOneWidget);
      await ctx.press([select]);

      expect(find.text('Sign in to Cabin'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('a server that has moved', () {
    testWidgets('is found on the network, and used once someone agrees', (tester) async {
      final ctx = await _startSignedOut(
        tester,
        {'GET /System/Info/Public': _onlyAt('10.0.0.9', _newInfo())},
        nearby: const [_moved],
      );

      await ctx.press([select]);
      expect(find.text('It answers at http://10.0.0.9:8096 now.'), findsOneWidget);
      expect(ctx.serverAddress, 'http://server');
      await ctx.shoot('server_moved');
      await ctx.press([select]);

      expect(ctx.serverAddress, 'http://10.0.0.9:8096');
      expect(find.byType(SignInScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is looked for on the network as soon with two addresses as with one', (tester) async {
      for (final others in <List<String>>[
        [],
        ['https://films.example.org'],
      ]) {
        final silence = Completer<Object?>();
        final ctx = await _startSignedOut(
          tester,
          {
            'GET /System/Info/Public': (ApiRequest request) =>
                request.uri.host == '10.0.0.9' ? _newInfo() : silence.future,
          },
          nearby: const [_moved],
        );
        others.map(Uri.parse).forEach(ctx.services.accounts.addressesOf('s1')!.add);

        await ctx.press([select]);
        expect(find.textContaining('Looking for'), findsOneWidget);
        await ctx.settle(connectAttemptTimeout);

        expect(find.text('It answers at http://10.0.0.9:8096 now.'), findsOneWidget, reason: 'with $others');
        await ctx.finish();
      }
    });

    testWidgets('can be given its address by hand', (tester) async {
      final ctx = await _startSignedOut(tester, {'GET /System/Info/Public': _silence});
      await ctx.press([select]);
      expect(find.text("Home doesn't answer"), findsOneWidget);
      await ctx.shoot('server_silent');
      await ctx.press([right, select]);

      ctx.server.answers['GET /System/Info/Public'] = _newInfo(id: 's2', name: 'Cabin');
      await ctx.enter('2');
      expect(find.text('That is Cabin, not Home.'), findsOneWidget);
      ctx.server.answers['GET /System/Info/Public'] = _newInfo();
      await ctx.enter('3');

      expect(ctx.serverAddress, 'http://server23');
      expect(find.byType(SignInScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('may be out of bounds for the app, and then the way leads to the settings', (tester) async {
      var opened = 0;
      final ctx = await _startSignedOut(tester, {'GET /System/Info/Public': _silence});
      ctx.platform.refusal = SearchRefused(openSettings: () async => opened++);

      await ctx.press([select]);
      expect(find.textContaining('keeps Everyfin from your home network'), findsOneWidget);
      await ctx.shoot('server_out_of_bounds');
      await ctx.press([right, select]);

      expect((opened, ctx.serverAddress), (1, 'http://server'));
      await ctx.finish();
    });

    testWidgets('is found from the first screen by whoever is signed in', (tester) async {
      final ctx = TestContext(
        tester,
        {'GET /UserViews': _silence, 'GET /System/Info/Public': _onlyAt('10.0.0.9', _newInfo())},
        nearby: const [_moved],
      );
      await ctx.start();
      await ctx.shoot('no_server');

      await ctx.press([right, select, select]);

      expect(ctx.serverAddress, 'http://10.0.0.9:8096');
      expect(ctx.server.to('/UserViews').last.uri.host, '10.0.0.9');
      await ctx.finish();
    });

    testWidgets('is also found when adding someone', (tester) async {
      final ctx = TestContext(
        tester,
        {'GET /System/Info/Public': _onlyAt('10.0.0.9', _newInfo())},
        nearby: const [_moved],
      );
      await ctx.start();
      await ctx.press([up, left, left, select]);
      await ctx.press([down, select]);
      expect(find.byType(ConnectScreen), findsOneWidget);

      await ctx.press([select]);
      await ctx.press([select]);
      expect(find.byType(SignInScreen), findsOneWidget);
      expect(ctx.serverAddress, 'http://10.0.0.9:8096');
      await ctx.back();
      await ctx.back();

      expect(find.byType(HomeShell), findsOneWidget);
      expect(ctx.session.client.baseUrl.host, '10.0.0.9');
      await ctx.finish();
    });

    testWidgets('leaves whoever is watching alone when it is where it was', (tester) async {
      final ctx = TestContext(tester, {'GET /System/Info/Public': _newInfo(), 'GET /QuickConnect/Enabled': false});
      await ctx.start();
      final session = ctx.session;
      await ctx.press([up, left, left, select]);
      await ctx.choose('Add someone');
      await ctx.press([select]);
      expect(find.byType(SignInScreen), findsOneWidget);

      await ctx.back();

      expect(find.byType(ConnectScreen), findsOneWidget);
      expect(ctx.session, session);
      await ctx.finish();
    });
  });

  group('another server at the old address', () {
    const refusals = {'GET /UserViews': 401, 'GET /Users/Me': 401};

    for (final (what, info) in [('it', _newInfo(id: 's2', name: 'Cabin')), ('a router', 401)]) {
      testWidgets('does not end the sign-in on the real one when $what refuses', (tester) async {
        final ctx = TestContext(tester, {...refusals, 'GET /System/Info/Public': info});
        await ctx.start();

        await ctx.services.checkSignIn('t1');
        await ctx.settle();

        expect(ctx.services.accounts.active.value?.token, 't1');
        await ctx.finish();
      });
    }

    testWidgets('can be signed in to from the first screen', (tester) async {
      final ctx = TestContext(tester, {
        ...refusals,
        'GET /System/Info/Public': _newInfo(id: 's2', name: 'Cabin'),
        'GET /QuickConnect/Enabled': false,
      });
      await ctx.start();

      await ctx.press([right, select]);
      expect(find.text('http://server belongs to Cabin now, not to Home.'), findsOneWidget);
      await ctx.press([select]);

      expect(find.text('Sign in to Cabin'), findsOneWidget);
      expect(ctx.services.accounts.active.value?.token, 't1');
      await ctx.finish();
    });
  });

  testWidgets('looking for a server can be called off, whatever comes of it', (tester) async {
    final looking = Completer<Object?>();
    final ctx = TestContext(tester, {'GET /UserViews': _silence, 'GET /System/Info/Public': looking});
    await ctx.start();
    await ctx.press([right, select]);
    expect(find.textContaining('Looking for'), findsOneWidget);

    await ctx.back();
    expect(find.textContaining('Looking for'), findsNothing);
    expect(find.text("Can't reach your server"), findsOneWidget);
    looking.complete(_newInfo(id: 's2', name: 'Cabin'));
    await ctx.settle();

    expect(find.text("Can't reach your server"), findsOneWidget);
    expect(find.textContaining('Cabin'), findsNothing);
    await ctx.finish();
  });

  group('a server that does not answer at first', () {
    testWidgets('is tried again without a press', (tester) async {
      final ctx = TestContext(tester, {'GET /UserViews': _silence});
      await ctx.start();
      expect(find.text("Can't reach your server"), findsOneWidget);

      ctx.server.answers['GET /UserViews'] = defaultAnswers['GET /UserViews'];
      await ctx.settle(const Duration(seconds: 6));
      expect(find.text('Continue watching'), findsOneWidget);
      await ctx.press([up, right, select]);

      expect(find.text('Film 0'), findsWidgets, reason: 'the arrows still work');
      expect(ctx.logger.errors.where((error) => error.contains('UserViews')).length, lessThan(2));
      await ctx.finish();
    });

    testWidgets('does not keep someone from switching to another person', (tester) async {
      final ctx = TestContext(tester, {'GET /UserViews': _silence});
      await ctx.start();

      await ctx.press([right, right, select]);

      expect(find.text('Add someone'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('gives the profile once it is back', (tester) async {
      final ctx = TestContext(tester, {'GET /Users/Me': _silence});
      await ctx.start();

      ctx.server.answers['GET /Users/Me'] = {'Id': 'u1', 'Name': 'Zoe'};
      await ctx.socket.close();
      await ctx.settle(const Duration(seconds: 3));

      expect(ctx.services.accounts.all.value.single.userName, 'Zoe');
      await ctx.finish();
    });
  });

  testWidgets('a certificate that ran out is not taken for a server that is off', (tester) async {
    final ctx = TestContext(tester, const {
      'GET /UserViews': CertificateNotTrusted(''),
      'GET /System/Info/Public': CertificateNotTrusted(''),
    });
    await ctx.start();
    expect(find.text("Your server's certificate isn't trusted or has expired"), findsOneWidget);

    await ctx.press([right, right, select]);
    await ctx.choose('Add someone');
    await ctx.press([down, select]);
    await ctx.enter('nas');

    await ctx.shoot('certificate');
    expect(find.text("Its certificate isn't trusted. At home, try http:// instead"), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a certificate that is refused because the TV is in 1970 is not blamed on the server', (tester) async {
    final ctx = TestContext(tester, const {'GET /UserViews': CertificateNotTrusted('', isClockUnset: true)});
    await ctx.start();

    expect(find.text("This TV's clock is wrong. Set it in the TV's settings first"), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('someone outside their hours is told so', (tester) async {
    final ctx = TestContext(tester, {'GET /UserViews': 403});
    await ctx.start();

    expect(find.textContaining("can't be used right now"), findsOneWidget);
    await ctx.finish();
  });

  group('the people on the page for signing in', () {
    List<Uri> facesOf(PictureServer pictures) => [
      for (final uri in pictures.requests)
        if (uri.path == '/UserImage') uri,
    ];

    testWidgets('have their faces, which go again when nobody signs in', (tester) async {
      final ctx = TestContext(tester, {
        'GET /System/Info/Public': _newInfo(id: 's2', name: 'Cabin'),
        'GET /QuickConnect/Enabled': false,
        'GET /Users/Public': [
          {'Id': 'u2', 'Name': 'Amy', 'PrimaryImageTag': 'tag'},
          {'Id': 'u3', 'Name': 'Ben'},
        ],
      });
      final pictures = ctx.servePictures();
      await ctx.start(isSignedIn: false);
      await ctx.press([select]);
      await ctx.enter('2');
      await ctx.settlePictures();

      expect(facesOf(pictures), [Uri.parse('http://2:8096/UserImage?userId=u2&tag=tag')]);
      expect(find.text('B'), findsOneWidget, reason: 'the letter of whoever has no picture');
      final [amy, other] = [
        for (final label in ['Amy', 'Someone else']) tester.getTopLeft(find.text(label)).dx,
      ];
      expect(amy, other);
      expect(ctx.platform.pictures.removed, isEmpty);
      await ctx.shoot('faces');

      await ctx.back();
      expect(ctx.platform.pictures.removed, ['s2']);
      await ctx.finish();
    });

    testWidgets('keep their faces on a server that someone here is on', (tester) async {
      final ctx = TestContext(tester, {});
      final pictures = ctx.servePictures();
      await ctx.start();
      final accounts = ctx.services.accounts;
      await accounts.update(accounts.all.value.single, (known) => known.copyWith(imageTag: () => 'mine'));
      ctx.server.answers.addAll({
        'GET /System/Info/Public': _newInfo(),
        'GET /QuickConnect/Enabled': false,
        'GET /Users/Public': 401,
      });
      await accounts.expire('t1');
      await ctx.settle();
      pictures.requests.clear();

      await ctx.press([select]);
      await ctx.settlePictures();
      expect(find.byType(SignInScreen), findsOneWidget);
      expect(facesOf(pictures), [Uri.parse('http://server/UserImage?userId=u1&tag=mine')]);

      await ctx.back();
      expect(ctx.platform.pictures.removed, isEmpty);
      await ctx.finish();
    });
  });

  group('signing in', () {
    testWidgets('shows what whoever runs the server has to say', (tester) async {
      final ctx = await _startSignedOut(tester, {
        'GET /Branding/Configuration': {'LoginDisclaimer': '**Welcome** to the test server'},
      });

      await ctx.press([select]);

      expect(find.text('Welcome to the test server'), findsOneWidget);
      await ctx.shoot('sign_in');
      await ctx.finish();
    });

    group('without the password', () {
      Future<TestContext> start(WidgetTester tester, Map<String, Object?> answers) async {
        final ctx = await _startSignedOut(tester, answers);
        await ctx.press([select]);
        await ctx.press([down, down, select]);
        await ctx.press([down, down, down, down, right, right, right, right, select]);
        return ctx;
      }

      testWidgets('takes the PIN the server wrote down', (tester) async {
        final ctx = await start(tester, {
          'POST /Users/ForgotPassword': {'Action': 'PinCode', 'PinFile': '/config/reset.json'},
          'POST /Users/ForgotPassword/Pin': 404,
          'POST /Users/AuthenticateByName': _newSession('t2'),
        });
        expect(ctx.server.to('/Users/ForgotPassword').single.body, {'EnteredUsername': 'Zed'});
        expect(find.textContaining('/config/reset.json'), findsOneWidget);

        await ctx.enter('aa');
        expect(find.textContaining("That's not the right PIN"), findsOneWidget);
        ctx.server.answers['POST /Users/ForgotPassword/Pin'] = {'Success': true};
        await ctx.enter('d1');
        expect(find.text('Your password is now D1'), findsOneWidget);
        await ctx.press([select]);

        expect(ctx.server.to('/Users/AuthenticateByName').single.body, {'Username': 'Zed', 'Pw': 'D1'});
        expect(ctx.services.accounts.active.value?.token, 't2');
        await ctx.finish();
      });

      for (final (action, message) in [
        ('InNetworkRequired', 'This only works on the home network of the server'),
        ('ContactAdmin', 'Ask whoever runs the server'),
      ]) {
        testWidgets('says what to do when the server answers $action', (tester) async {
          final ctx = await start(tester, {
            'POST /Users/ForgotPassword': {'Action': action},
          });

          expect(find.text(message), findsOneWidget);
          await ctx.finish();
        });
      }
    });
  });

  group('Quick Connect at a desk', () {
    const page = 'http://films:8096/web/#/quickconnect?code=482913';

    Future<TestContext> startAtDesk(WidgetTester tester, [Map<String, Object?> answers = const {}]) async {
      final ctx = TestContext(tester, {
        'GET /System/Info/Public': _newInfo(),
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Initiate': {'Code': '482913', 'Secret': 'x'},
        'GET /QuickConnect/Connect': {'Authenticated': false},
        'GET /Users/Public': [
          {'Id': 'u1', 'Name': 'Zed'},
        ],
        ...answers,
      });
      ctx.platform.otherApps = FakeApps();
      await ctx.start(isSignedIn: false, window: const Size(1280, 800));
      await ctx.press([select]);
      await ctx.enter('films');
      return ctx;
    }

    testWidgets('goes on in the browser', (tester) async {
      final ctx = await startAtDesk(tester);
      expect(ctx.isHighlighted('Zed'), isTrue);
      await ctx.shoot('desk_sign_in');

      await ctx.press([left]);
      expect(ctx.isHighlighted('Open in your browser'), isTrue);
      await ctx.press([select]);
      expect('${ctx.platform.otherApps!.opened.single}', page);

      await ctx.press([right]);
      expect(ctx.isHighlighted('Zed'), isTrue);
      ctx.platform.otherApps!.canOpen = false;
      await TestMouse(ctx).click(find.text('Open in your browser'));
      expect(find.text(page), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says which name was refused, and keeps the password to be looked at', (tester) async {
      final ctx = await startAtDesk(tester, {'POST /Users/AuthenticateByName': 401});
      final mouse = TestMouse(ctx);
      await mouse.click(find.text('Someone else'));
      final [name, password] = tester.widgetList<EditableText>(find.byType(EditableText)).toList();
      expect(name.keyboardType, TextInputType.emailAddress);

      name.controller.text = 'zack ';
      password.controller.text = 'secret';
      await mouse.click(find.text('Done'));

      expect(find.textContaining('refused “zack” with this password'), findsWidgets);
      final again = tester.widgetList<EditableText>(find.byType(EditableText)).last;
      expect((again.controller.text, again.obscureText, again.focusNode.hasFocus), ('secret', true, true));
      await ctx.finish();
    });

    testWidgets('leads back to the list when the server no longer offers it', (tester) async {
      final ctx = await startAtDesk(tester);
      await ctx.press([left]);

      ctx.server.answers['GET /QuickConnect/Connect'] = 500;
      await ctx.settle(const Duration(seconds: 10));

      expect(find.text('Open in your browser'), findsNothing);
      expect(ctx.isHighlighted('Zed'), isTrue);
      await ctx.finish();
    });
  });
}
