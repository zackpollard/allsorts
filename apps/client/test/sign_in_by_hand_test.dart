import 'dart:async';

import 'package:client/components/button_tiles.dart';
import 'package:client/components/desk_field.dart';
import 'package:client/components/face.dart';
import 'package:client/components/face_grid.dart';
import 'package:client/components/qr_view.dart';
import 'package:client/constants.dart';
import 'package:client/screens/connect_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/screens/pin_screen.dart';
import 'package:client/screens/sign_in_by_hand.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);
const _home = DiscoveredServer(id: 's1', name: 'Home', address: 'http://10.0.0.2:8096');
const _amy = {'Id': 'u2', 'Name': 'Amy', 'HasPassword': false};
const _zed = {'Id': 'u1', 'Name': 'Zed', 'HasPassword': true};
const _tom = {'Id': 'u3', 'Name': 'Tom', 'HasPassword': true};

const _info = {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true};

/// Lets in whoever has no password, and everyone else with "pw".
Object? _letIn(ApiRequest request) {
  final {'Username': name, 'Pw': password} = (request.body! as Map<String, Object?>).cast<String, String>();
  final id = switch (name) {
    'Amy' => 'u2',
    'Tom' => 'u3',
    'Zed' => 'u1',
    _ => 'u9',
  };
  return password == (name == 'Amy' ? '' : 'pw')
      ? {
          'User': {'Id': id, 'Name': name},
          'AccessToken': 'token of $name',
        }
      : const ApiResponse(401);
}

Future<TestContext> _start(
  WidgetTester tester, {
  Map<String, Object?> answers = const {},
  List<DiscoveredServer> nearby = const [_home],
  bool isSignedIn = false,
  Size phone = _phone,
  EdgeInsets edges = _edges,
  double textScale = 1,
}) async {
  final ctx = TestContext(tester, {
    'GET /System/Info/Public': _info,
    'GET /QuickConnect/Enabled': true,
    'POST /QuickConnect/Initiate': {'Code': '482913', 'Secret': 'x'},
    'GET /QuickConnect/Connect': {'Authenticated': false},
    'GET /Users/Public': [_zed, _amy, _tom],
    'POST /Users/AuthenticateByName': _letIn,
    ...answers,
  }, nearby: nearby);
  await ctx.start(isSignedIn: isSignedIn, phone: phone, edges: edges, textScale: textScale);
  return ctx;
}

extension on TestContext {
  Future<void> tap(String text) async {
    await fingers.tap(tester.getCenter(find.textContaining(text, findRichText: true).last));
    await settle();
  }

  Future<void> fill(String label, String text) async {
    await tester.enterText(find.descendant(of: _field(label), matching: find.byType(EditableText)), text);
    await settle();
  }

  Future<void> openKeyboard({double height = 336}) async {
    tester.view.viewInsets = FakeViewPadding(bottom: height);
    addTearDown(tester.view.resetViewInsets);
    await settle();
  }
}

/// Someone here already, who still has to say who they are unless they were the last.
Account _newAccount(String id, String name, {String? pin, String server = 's1', String? token = 't'}) => Account(
  serverId: server,
  serverName: server == 's1' ? 'Home' : 'Cabin',
  userId: id,
  userName: name,
  token: token,
  pin: pin,
);

Finder _field(String label) => find.byWidgetPredicate((widget) => widget is DeskField && widget.label == label);

String _textIn(WidgetTester tester, String label) => tester.widget<DeskField>(_field(label)).controller.text;

void main() {
  group('the first start on a phone', () {
    testWidgets('shows who the server knows, and nothing else', (tester) async {
      final ctx = await _start(tester);
      await ctx.shoot('servers');
      expect(find.text('Found on your network'), findsOneWidget);

      await ctx.tap('Home');

      expect(tester.widgetList<Face>(find.byType(Face)).map((face) => face.name), ['Zed', 'Amy', 'Tom']);
      expect(find.byType(DeskField), findsNothing);
      expect(find.byType(QrView), findsNothing);
      expect(ctx.server.to('/QuickConnect/Initiate'), isEmpty);
      expectTargets(tester);
      await ctx.shoot('people');
      await ctx.finish();
    });

    testWidgets('lets someone without a password in with one tap', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');

      await ctx.tap('Amy');

      expect(ctx.server.to('/Users/AuthenticateByName').single.body, {'Username': 'Amy', 'Pw': ''});
      expect(ctx.services.accounts.active.value?.userName, 'Amy');
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says why that did not work, and lets them try again', (tester) async {
      final ctx = await _start(tester, answers: {'POST /Users/AuthenticateByName': 403});
      await ctx.tap('Home');

      await ctx.tap('Amy');
      expect(find.textContaining("can't sign in right now"), findsOneWidget);
      ctx.server.answers['POST /Users/AuthenticateByName'] = _letIn;
      await ctx.tap('Amy');

      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('asks someone for their password below their face', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Zed');
      expect(find.byType(DeskField), findsOneWidget);
      expect(tester.widget<DeskField>(_field('Password')).focusNode!.hasFocus, isTrue);

      await ctx.openKeyboard();
      await ctx.fill('Password', 'wrong');
      await ctx.tap('Sign in');
      final refusal = find.text('Home refused “Zed” with this password. The eye shows what was typed.');
      expect(refusal, findsOneWidget);
      expect(tester.widget<Text>(refusal).style?.color, Palette.problem, reason: 'nobody overlooks it');
      expect(_textIn(tester, 'Password'), 'wrong');
      expect(
        tester.widget<DeskField>(_field('Password')).controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
        reason: 'what is typed next takes its place',
      );
      await ctx.shoot('wrong_password');

      await ctx.fill('Password', 'pw');
      expect(find.textContaining('refused'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await ctx.settle();
      expect(ctx.server.to('/Users/AuthenticateByName').last.body, {'Username': 'Zed', 'Pw': 'pw'});
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says that the line may stay empty, because servers no longer tell who has no password', (
      tester,
    ) async {
      final ctx = await _start(
        tester,
        answers: {
          'GET /Users/Public': [
            {..._amy, 'HasPassword': true},
          ],
        },
      );
      await ctx.tap('Home');
      await ctx.tap('Amy');
      expect(find.text('If you have one'), findsOneWidget);
      await ctx.shoot('may_stay_empty');

      await ctx.tap('Sign in');

      expect(ctx.server.to('/Users/AuthenticateByName').single.body, {'Username': 'Amy', 'Pw': ''});
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('asks for a password when somebody has one by now', (tester) async {
      final ctx = await _start(tester, answers: {'POST /Users/AuthenticateByName': 401});
      await ctx.tap('Home');
      ctx.server.answers['GET /Users/Public'] = [
        {..._amy, 'HasPassword': true},
      ];

      await ctx.tap('Amy');
      expect(find.text('Home refused “Amy” without a password.'), findsOneWidget);
      expect(tester.widget<DeskField>(_field('Password')).focusNode!.hasFocus, isTrue);
      await ctx.shoot('has_password_by_now');

      await ctx.back();
      expect(find.textContaining('refused'), findsNothing);
      await ctx.tap('Amy');
      expect(_field('Password'), findsOneWidget);
      expect(ctx.server.to('/Users/AuthenticateByName'), hasLength(1), reason: 'the list says so now');
      await ctx.finish();
    });

    testWidgets('leaves whoever types a name alone when somebody else is refused', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await _start(tester, answers: {'POST /Users/AuthenticateByName': answer});
      await ctx.tap('Home');
      await ctx.tap('Amy');
      await ctx.tap('Add someone');
      await ctx.fill('Name', 'To');

      answer.completeError(const RequestRejected(401, '/Users/AuthenticateByName'));
      await ctx.settle();

      expect(_textIn(tester, 'Name'), 'To');
      await ctx.back();
      expect(find.text('Home refused “Amy” without a password.'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says so when nothing was typed', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Zed');

      await ctx.tap('Sign in');

      expect(find.text('Home refused “Zed” without a password.'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has a form for whoever is not on the list', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Add someone');
      await ctx.openKeyboard();
      await ctx.shoot('form');
      expect(find.byType(Face), findsNothing, reason: 'the page before has them all');
      expectTargets(tester);

      await ctx.tap('Sign in');
      expect(find.text('Enter your name first'), findsOneWidget);
      expect(ctx.server.to('/Users/AuthenticateByName'), isEmpty);

      await ctx.fill('Name', ' Tom ');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await ctx.settle();
      expect(tester.widget<DeskField>(_field('Password')).focusNode!.hasFocus, isTrue);
      await ctx.fill('Password', 'pw');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await ctx.settle();

      expect(ctx.server.to('/Users/AuthenticateByName').single.body, {'Username': 'Tom', 'Pw': 'pw'});
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has the form at once where the server lists nobody', (tester) async {
      final ctx = await _start(tester, answers: {'GET /Users/Public': const <Object?>[]});

      await ctx.tap('Home');

      expect(_field('Name'), findsOneWidget);
      expect(find.text('Add someone'), findsNothing);
      await ctx.finish();
    });

    testWidgets('does not wait long for a server that will not say who is there', (tester) async {
      final ctx = await _start(tester, answers: {'GET /Users/Public': Completer<Object?>()});
      await ctx.tap('Home');
      expect(_field('Name'), findsNothing);

      await ctx.settle(faceLimit);

      expect(_field('Name'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('still shows whom a slow server lists later, above what was typed meanwhile', (tester) async {
      final people = Completer<Object?>();
      final ctx = await _start(tester, answers: {'GET /Users/Public': people});
      await ctx.tap('Home');
      await ctx.settle(faceLimit);
      await ctx.fill('Name', 'To');

      people.complete([_zed, _amy, _tom]);
      await ctx.settle();

      await ctx.shoot('late_faces');
      expect(_textIn(tester, 'Name'), 'To');
      expect(tester.widgetList<Face>(find.byType(Face)).map((face) => face.name), ['Zed', 'Amy', 'Tom']);
      await ctx.finish();
    });

    testWidgets('says so when the server is away, and goes on once it is back', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Zed');
      await ctx.fill('Password', 'pw');
      ctx.server.answers['POST /Users/AuthenticateByName'] = const ServerUnreachable('');

      await ctx.tap('Sign in');
      expect(find.text("Can't reach your server"), findsOneWidget);
      expect(tester.widget<DeskField>(_field('Password')).controller.selection.isCollapsed, isTrue);
      ctx.server.answers['POST /Users/AuthenticateByName'] = _letIn;
      await ctx.tap('Sign in');

      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('lets nobody in who went back meanwhile', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await _start(tester, answers: {'POST /Users/AuthenticateByName': answer});
      await ctx.tap('Home');
      await ctx.tap('Zed');
      await ctx.fill('Password', 'pw');
      await ctx.tap('Sign in');
      await ctx.shoot('busy');

      await ctx.back();
      answer.complete({
        'User': {'Id': 'u1', 'Name': 'Zed'},
        'AccessToken': 'late',
      });
      await ctx.settle();

      expect(ctx.services.accounts.all.value, isEmpty);
      expect(find.byType(FaceGrid), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leads back to the servers from every page', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Add someone');

      await ctx.tap('Another server');

      expect(find.byType(ConnectScreen), findsOneWidget);
      expect(find.byType(SignInByHand), findsNothing);
      expect(ctx.platform.pictures.removed, ['s1']);
      await ctx.finish();
    });
  });

  group('the address of a server', () {
    testWidgets('is asked for until one answers there', (tester) async {
      final ctx = await _start(
        tester,
        nearby: const [],
        answers: {
          'GET /System/Info/Public': (ApiRequest request) =>
              request.uri.host == 'films' ? _info : throw const ServerUnreachable(''),
        },
      );
      expect(find.text('No servers found on your network'), findsOneWidget);
      await ctx.shoot('no_servers');
      await ctx.tap('Enter an address');
      expect(tester.widget<EditableText>(find.byType(EditableText)).keyboardType, TextInputType.url);
      await ctx.openKeyboard();
      await ctx.shoot('address');
      expectTargets(tester);

      await ctx.fill('Server address', 'films2');
      await ctx.tap('Connect');
      expect(find.text('Nothing answered at that address'), findsOneWidget);
      expect(_textIn(tester, 'Server address'), 'films2');
      await ctx.fill('Server address', 'films');
      expect(find.text('Nothing answered at that address'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await ctx.settle();
      expect(find.text('Sign in to Home'), findsOneWidget);

      await ctx.back();
      expect(_textIn(tester, 'Server address'), 'films');
      await ctx.tap('Connect');
      await ctx.tap('Another server');
      expect(find.text('Choose your server'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is asked for once however often the button is pressed', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await _start(tester, nearby: const [], answers: {'GET /System/Info/Public': answer});
      await ctx.tap('Enter an address');
      await ctx.fill('Server address', 'http://films');

      await ctx.tap('Connect');
      final asked = ctx.server.to('/System/Info/Public').length;
      await ctx.tap('Connect');

      expect(ctx.server.to('/System/Info/Public').length, asked);
      answer.complete(_info);
      await ctx.settle();
      expect(find.byType(SignInByHand), findsOneWidget);
      await ctx.finish();
    });

    for (final (name, wait) in [
      ('gone', const Duration(seconds: 1)),
      ('on its way out', const Duration(milliseconds: 20)),
    ]) {
      testWidgets('leads nowhere once its page is $name', (tester) async {
        final answer = Completer<Object?>();
        final ctx = await _start(tester, nearby: const [], answers: {'GET /System/Info/Public': answer});
        await ctx.tap('Enter an address');
        await ctx.fill('Server address', 'http://films');
        await ctx.tap('Connect');

        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(wait);
        answer.complete(_info);
        await ctx.settle();

        expect(find.byType(SignInByHand), findsNothing);
        expect(find.text('Choose your server'), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('can be typed in peace when a server that was chosen before answers', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await _start(tester, answers: {'GET /System/Info/Public': answer});
      await ctx.tap('Home');
      await ctx.tap('Enter an address');
      await ctx.fill('Server address', 'fil');

      answer.complete(_info);
      await ctx.settle();

      expect(find.byType(SignInByHand), findsNothing);
      expect(_textIn(tester, 'Server address'), 'fil');
      await ctx.finish();
    });
  });

  group('the code of another device', () {
    testWidgets('is only asked for when someone wants it, and lets them in', (tester) async {
      final ctx = await _start(tester);
      ctx.platform.otherApps = FakeApps();
      await ctx.tap('Home');
      await ctx.tap('Add someone');
      expect(ctx.server.to('/QuickConnect/Initiate'), isEmpty);

      await ctx.tap('Use a device that is signed in');
      expect(find.text('482 913'), findsOneWidget);
      expect(
        tester.widget<QrView>(find.byType(QrView)).address,
        allOf(startsWith('$doorstepAddress#'), contains('?code=482913')),
      );
      await ctx.shoot('code');
      await ctx.tap('Open in your browser');
      expect('${ctx.platform.otherApps!.opened.single}', endsWith('/web/#/quickconnect?code=482913'));
      ctx.server.answers.addAll({
        'GET /QuickConnect/Connect': {'Authenticated': true},
        'POST /Users/AuthenticateWithQuickConnect': {
          'User': {'Id': 'u1', 'Name': 'Zed'},
          'AccessToken': 't2',
        },
      });
      await ctx.settle(const Duration(seconds: 10));

      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.settle(lateGuestLimit);
      await ctx.finish();
    });

    testWidgets('ends when they go back', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Zed');
      await ctx.tap('Use a device that is signed in');
      await ctx.back();
      final asked = ctx.server.to('/QuickConnect/Connect').length;

      await ctx.settle(const Duration(seconds: 20));

      expect(ctx.server.to('/QuickConnect/Connect').length, asked);
      expect(_field('Password'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is not offered by a server without it', (tester) async {
      final ctx = await _start(tester, answers: {'GET /QuickConnect/Enabled': false});
      await ctx.tap('Home');

      await ctx.tap('Zed');

      expect(find.text('Use a device that is signed in'), findsNothing);
      await ctx.finish();
    });

    testWidgets('can be asked for again when there was none', (tester) async {
      final ctx = await _start(tester, answers: {'POST /QuickConnect/Initiate': 401});
      await ctx.tap('Home');
      await ctx.tap('Zed');
      await ctx.tap('Use a device that is signed in');
      expect(find.text('Quick Connect is turned off'), findsOneWidget);

      ctx.server.answers['POST /QuickConnect/Initiate'] = {'Code': '111222', 'Secret': 'x'};
      await ctx.tap('Try again');

      expect(find.text('111 222'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('without the password', () {
    testWidgets('the PIN of the server becomes the new one, and lets someone in', (tester) async {
      final ctx = await _start(
        tester,
        answers: {
          'POST /Users/ForgotPassword': {'Action': 'PinCode', 'PinFile': '/config/reset.json'},
          'POST /Users/ForgotPassword/Pin': {'Success': true},
          'POST /Users/AuthenticateByName': {
            'User': {'Id': 'u1', 'Name': 'Zed'},
            'AccessToken': 't2',
          },
        },
      );
      await ctx.tap('Home');
      await ctx.tap('Zed');

      await ctx.tap('Forgot your password?');
      expect(ctx.server.to('/Users/ForgotPassword').single.body, {'EnteredUsername': 'Zed'});
      expect(find.textContaining('/config/reset.json'), findsOneWidget);
      await ctx.fill('PIN from the server', 'd1');
      await ctx.tap('Done');
      await ctx.tap('OK');

      expect(ctx.server.to('/Users/AuthenticateByName').single.body, {'Username': 'Zed', 'Pw': 'D1'});
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('nothing is asked before there is a name', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Add someone');

      await ctx.tap('Forgot your password?');

      expect(find.text('Enter your name first'), findsOneWidget);
      expect(ctx.server.to('/Users/ForgotPassword'), isEmpty);
      await ctx.finish();
    });
  });

  group('adding someone', () {
    testWidgets('has the form at once, with whoever is not here yet above it', (tester) async {
      final ctx = await _start(tester, isSignedIn: true);
      addPerson(tester.element(find.byType(HomeShell)));
      await tester.pump();
      await tester.pump();
      expect(find.byType(SignInByHand), findsOneWidget);
      await ctx.settle();
      expect(tester.widgetList<Face>(find.byType(Face)).map((face) => face.name), ['Amy', 'Tom']);
      expect(ctx.server.to('/QuickConnect/Initiate'), isEmpty);

      await ctx.tap('Tom');
      expect(_textIn(tester, 'Name'), 'Tom');
      expect(tester.widget<DeskField>(_field('Password')).focusNode!.hasFocus, isTrue);
      await ctx.openKeyboard();
      await ctx.shoot('adding');
      await ctx.fill('Password', 'pw');
      await ctx.tap('Sign in');

      expect(ctx.services.accounts.active.value?.userName, 'Tom');
      expect(ctx.services.accounts.all.value, hasLength(2));
      await ctx.finish();
    });

    testWidgets('lets in whoever has no password with one tap', (tester) async {
      final ctx = await _start(tester, isSignedIn: true);
      addPerson(tester.element(find.byType(HomeShell)));
      await ctx.settle();

      await ctx.tap('Amy');

      expect(ctx.services.accounts.active.value?.userName, 'Amy');
      await ctx.finish();
    });

    testWidgets('leads to another server, also when this one is gone', (tester) async {
      final ctx = await _start(tester, isSignedIn: true, nearby: const []);
      ctx.server.answers['GET /System/Info/Public'] = const ServerUnreachable('');
      addPerson(tester.element(find.byType(HomeShell)));
      await ctx.settle();
      expect(find.text("Home doesn't answer"), findsOneWidget);
      await ctx.shoot('server_away');

      await ctx.tap('Cancel');
      expect(_field('Name'), findsOneWidget);
      await ctx.tap('Another server');

      expect(find.byType(ConnectScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('starts with the servers where people are on several', (tester) async {
      final ctx = await _start(tester, isSignedIn: true, nearby: const []);
      await ctx.services.accounts.signIn(_newAccount('u5', 'Kim', server: 's2'), address: Uri.parse('http://cabin'));
      await ctx.settle();

      addPerson(tester.element(find.byType(HomeShell)));
      await ctx.settle();

      expect(find.byType(ConnectScreen), findsOneWidget);
      await ctx.tap('Cabin');
      expect(find.byType(SignInByHand), findsOneWidget);
      await ctx.finish();
    });
  });

  group('a server that is looked for behind the page', () {
    /// Nothing answers where the server was. It is at its other address, and says so once that is completed.
    Future<(TestContext, Completer<void>)> startOutside(
      WidgetTester tester, {
      Map<String, Object?> answers = const {},
    }) async {
      final found = Completer<void>();
      final ctx = await _start(tester, isSignedIn: true, nearby: const [], answers: answers);
      ctx.server.answers['GET /System/Info/Public'] = (ApiRequest request) async {
        await found.future;
        return request.uri.host == 'films.example.org' ? _info : throw const ServerUnreachable('');
      };
      ctx.services.accounts.addressesOf('s1')!.add(Uri.parse('https://films.example.org'));
      addPerson(tester.element(find.byType(HomeShell)));
      await ctx.settle();
      return (ctx, found);
    }

    Iterable<String> hostsOf(TestContext ctx, String path) => ctx.server.to(path).map((request) => request.uri.host);

    testWidgets('leaves what was typed when it is at its other address', (tester) async {
      final (ctx, found) = await startOutside(tester);
      await ctx.fill('Name', 'Tom');
      await ctx.fill('Password', 'pw');

      found.complete();
      await ctx.settle();

      expect(find.text('films.example.org'), findsOneWidget);
      expect((_textIn(tester, 'Name'), _textIn(tester, 'Password')), ('Tom', 'pw'));
      await ctx.tap('Sign in');
      expect(hostsOf(ctx, '/Users/AuthenticateByName'), ['films.example.org']);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says why it refused somebody there', (tester) async {
      final (ctx, found) = await startOutside(tester);
      await ctx.fill('Name', 'Tom');
      await ctx.fill('Password', 'wrong');
      await ctx.tap('Sign in');

      found.complete();
      await ctx.settle();

      expect(hostsOf(ctx, '/Users/AuthenticateByName'), ['films.example.org']);
      expect(find.textContaining('Home refused “Tom” with this password.'), findsOneWidget);
      expect((_textIn(tester, 'Name'), _textIn(tester, 'Password')), ('Tom', 'wrong'));
      await ctx.finish();
    });

    testWidgets('gives the code for another device where it is', (tester) async {
      final (ctx, found) = await startOutside(tester);
      await ctx.tap('Use a device that is signed in');
      expect(ctx.server.to('/QuickConnect/Initiate'), isEmpty);

      found.complete();
      await ctx.settle();

      expect(find.text('482 913'), findsOneWidget);
      expect({...hostsOf(ctx, '/QuickConnect/Initiate')}, {'films.example.org'});
      await ctx.finish();
    });

    testWidgets('is looked for again by whoever wants the code once more', (tester) async {
      final (ctx, found) = await startOutside(tester);
      ctx.server.answers['GET /System/Info/Public'] = const ServerUnreachable('');
      found.completeError(const ServerUnreachable(''));
      await ctx.settle();
      await ctx.tap('Cancel');
      await ctx.tap('Use a device that is signed in');
      expect(find.text("Home doesn't answer"), findsOneWidget, reason: 'someone waits for it on this page');
      await ctx.tap('Cancel');
      expect(find.text("Can't reach your server"), findsOneWidget);
      expect(ctx.server.to('/QuickConnect/Initiate'), isEmpty);
      await ctx.shoot('no_code');

      ctx.server.answers['GET /System/Info/Public'] = (ApiRequest request) =>
          request.uri.host == 'films.example.org' ? _info : throw const ServerUnreachable('');
      await ctx.tap('Try again');

      expect(find.text('482 913'), findsOneWidget);
      expect({...hostsOf(ctx, '/QuickConnect/Initiate')}, {'films.example.org'});
      await ctx.finish();
    });

    testWidgets('asks nothing over a page about another one', (tester) async {
      final (ctx, found) = await startOutside(tester);
      await ctx.tap('Another server');
      await ctx.tap('Enter an address');
      await ctx.fill('Server address', 'fil');

      found.completeError(const ServerUnreachable(''));
      await ctx.settle();
      expect(find.text("Home doesn't answer"), findsNothing);
      expect(_textIn(tester, 'Server address'), 'fil');

      await ctx.back();
      await ctx.back();
      await ctx.fill('Name', 'Tom');
      await ctx.tap('Sign in');
      expect(find.text("Home doesn't answer"), findsOneWidget);
      await ctx.finish();
    });
  });

  group('someone the server has signed out', () {
    Future<TestContext> startOut(
      WidgetTester tester, {
      Map<String, Object?> answers = const {},
      List<DiscoveredServer> nearby = const [],
      String? pin,
    }) async {
      final ctx = await _start(tester, isSignedIn: true, answers: answers, nearby: nearby);
      final accounts = ctx.services.accounts;
      await accounts.update(accounts.all.value.single, (known) => known.copyWith(pin: () => pin));
      await accounts.expire('t1');
      await ctx.settle();
      expect(find.byType(PeopleScreen), findsOneWidget);
      return ctx;
    }

    testWidgets('comes back with nothing but their password', (tester) async {
      final ctx = await startOut(tester);
      expect(find.text('Signed out'), findsOneWidget);
      await ctx.shoot('signed_out');

      await ctx.tap('Zed');
      expect(find.byType(FaceGrid), findsNothing);
      expect(_field('Name'), findsNothing);
      await ctx.fill('Password', 'pw');
      await ctx.tap('Sign in');

      expect(find.byType(HomeShell), findsOneWidget);
      expect(ctx.services.accounts.all.value, hasLength(1));
      await ctx.finish();
    });

    testWidgets('is in with one tap when they have no password', (tester) async {
      final ctx = await startOut(
        tester,
        answers: {
          'GET /Users/Public': [
            {..._zed, 'HasPassword': false},
          ],
          'POST /Users/AuthenticateByName': {
            'User': {'Id': 'u1', 'Name': 'Zed'},
            'AccessToken': 't2',
          },
        },
      );

      await ctx.tap('Zed');

      expect(ctx.server.to('/Users/AuthenticateByName').single.body, {'Username': 'Zed', 'Pw': ''});
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('still has to enter their PIN then', (tester) async {
      final ctx = await startOut(
        tester,
        pin: '1234',
        answers: {
          'GET /Users/Public': [
            {..._zed, 'HasPassword': false},
          ],
          'POST /Users/AuthenticateByName': {
            'User': {'Id': 'u1', 'Name': 'Zed'},
            'AccessToken': 't2',
          },
        },
      );

      await ctx.tap('Zed');

      expect(find.byType(HomeShell), findsNothing);
      expect(find.byType(SignInByHand), findsNothing);
      expect(find.byType(PeopleScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('finds the server where it has moved', (tester) async {
      final ctx = await startOut(
        tester,
        nearby: const [_home],
        answers: {
          'GET /System/Info/Public': (ApiRequest request) =>
              request.uri.host == '10.0.0.2' ? _info : throw const ServerUnreachable(''),
        },
      );
      await ctx.tap('Zed');
      expect(find.text('It answers at http://10.0.0.2:8096 now.'), findsOneWidget);

      await ctx.tap('Use it');
      await ctx.fill('Password', 'pw');
      await ctx.tap('Sign in');

      expect(ctx.server.to('/Users/AuthenticateByName').single.uri.host, '10.0.0.2');
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('sends no password to a server that took over the address', (tester) async {
      final answer = Completer<Object?>();
      final ctx = await startOut(tester);
      ctx.server.answers['GET /System/Info/Public'] = answer;
      await ctx.tap('Zed');
      await ctx.fill('Password', 'pw');
      await ctx.tap('Sign in');

      answer.complete({..._info, 'Id': 's2', 'ServerName': 'Cabin'});
      await ctx.settle();
      await ctx.tap('Sign in to it');

      expect(find.text('Sign in to Cabin'), findsOneWidget);
      expect(ctx.server.to('/Users/AuthenticateByName'), isEmpty);
      await ctx.finish();
    });

    testWidgets('can type on when the server says late that they have no password', (tester) async {
      final people = Completer<Object?>();
      final ctx = await startOut(tester, answers: {'GET /Users/Public': people});
      await ctx.tap('Zed');
      await ctx.fill('Password', 'p');

      people.complete([
        {..._zed, 'HasPassword': false},
      ]);
      await ctx.settle();

      expect(ctx.server.to('/Users/AuthenticateByName'), isEmpty);
      expect(_textIn(tester, 'Password'), 'p');
      await ctx.finish();
    });

    testWidgets('is asked who they are where another server took over the address', (tester) async {
      final ctx = await startOut(
        tester,
        answers: {
          'GET /System/Info/Public': {..._info, 'Id': 's2', 'ServerName': 'Cabin'},
          'GET /Users/Public': [_amy, _tom],
        },
      );
      await ctx.tap('Zed');

      await ctx.tap('Sign in to it');

      expect(find.text('Sign in to Cabin'), findsOneWidget);
      expect(tester.widgetList<Face>(find.byType(Face)).map((face) => face.name), ['Amy', 'Tom']);
      await ctx.finish();
    });
  });

  group('a password manager', () {
    Future<List<Object?>> keptBy(TestContext ctx, Future<void> Function() act) async {
      ctx.tester.testTextInput.log.clear();
      await act();
      return [
        for (final call in ctx.tester.testTextInput.log)
          if (call.method == 'TextInput.finishAutofillContext') call.arguments,
      ];
    }

    testWidgets('can fill in both fields, and keeps only what let someone in', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Add someone');
      expect(tester.widget<DeskField>(_field('Name')).autofillHints, [AutofillHints.username]);
      expect(tester.widget<DeskField>(_field('Password')).autofillHints, [AutofillHints.password]);
      await ctx.fill('Name', 'Tom');
      await ctx.fill('Password', 'wrong');
      expect(
        await keptBy(ctx, () async {
          await ctx.tap('Sign in');
          await ctx.back();
        }),
        [false],
      );

      await ctx.tap('Add someone');
      await ctx.fill('Name', 'Tom');
      await ctx.fill('Password', 'pw');
      final answer = Completer<Object?>();
      ctx.server.answers['POST /Users/AuthenticateByName'] = answer;
      expect(
        await keptBy(ctx, () async {
          await ctx.tap('Sign in');
          answer.complete({
            'User': {'Id': 'u3', 'Name': 'Tom'},
            'AccessToken': 'new',
          });
          await ctx.settle();
        }),
        [true],
      );
      await ctx.finish();
    });

    testWidgets('keeps nothing that nobody has confirmed', (tester) async {
      final ctx = await _start(tester, answers: {'POST /Users/AuthenticateByName': Completer<Object?>()});
      await ctx.tap('Home');
      await ctx.tap('Zed');
      await ctx.fill('Password', 'perhaps');

      expect(
        await keptBy(ctx, () async {
          await ctx.tap('Sign in');
          await ctx.back();
        }),
        [false],
      );
      await ctx.finish();
    });

    testWidgets('knows whose password a page asks for', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Zed');

      final fields = tester.testTextInput.setClientArgs!['fields'] as List<Object?>;
      expect(
        {
          for (final field in fields.cast<Map<String, Object?>>())
            if (field['autofill'] case {'hints': [final String hint], 'editingValue': {'text': final String text}})
              hint: text,
        },
        {AutofillHints.username: 'Zed', AutofillHints.password: ''},
      );
      await ctx.finish();
    });
  });

  group('the keyboard', () {
    for (final (name, phone, edges, keyboard) in [
      ('a small phone', const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 270.0),
      ('a phone on its side', const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 200.0),
    ]) {
      testWidgets('leaves the fields and the button in sight on $name', (tester) async {
        final ctx = await _start(tester, phone: phone, edges: edges);
        await ctx.tap('Home');
        await ctx.tap('Add someone');

        await ctx.openKeyboard(height: keyboard);
        await ctx.shoot('keyboard_$name');

        final button = tester.getRect(find.widgetWithText(BroadButton, 'Sign in'));
        expect(tester.getRect(_field('Name')).top, greaterThan(edges.top));
        expect(tester.getRect(_field('Password')).bottom, lessThan(button.top));
        expect(button.bottom, lessThanOrEqualTo(phone.height - keyboard));
        expectTargets(tester);
        await ctx.finish();
      });
    }

    testWidgets('leaves the button in sight when the faces come later', (tester) async {
      const phone = Size(360, 640);
      final people = Completer<Object?>();
      final ctx = await _start(tester, isSignedIn: true, phone: phone, answers: {'GET /Users/Public': people});
      addPerson(tester.element(find.byType(HomeShell)));
      await ctx.openKeyboard(height: 270);
      expect(find.byType(Face), findsNothing);

      people.complete([_zed, _amy, _tom]);
      await ctx.settle();

      expect(find.byType(Face), findsNWidgets(2));
      expect(
        tester.getBottomLeft(find.widgetWithText(BroadButton, 'Sign in')).dy,
        lessThanOrEqualTo(phone.height - 270),
      );
      await ctx.finish();
    });

    testWidgets('leaves what was typed when the phone is turned', (tester) async {
      final ctx = await _start(tester);
      await ctx.tap('Home');
      await ctx.tap('Add someone');
      await ctx.openKeyboard();
      await ctx.fill('Name', 'Tom');
      await ctx.fill('Password', 'pw');

      tester.view.physicalSize = const Size(844, 390);
      await ctx.openKeyboard(height: 200);

      expect((_textIn(tester, 'Name'), _textIn(tester, 'Password')), ('Tom', 'pw'));
      expect(tester.widget<DeskField>(_field('Password')).focusNode!.hasFocus, isTrue);
      await ctx.finish();
    });
  });

  group("who's watching", () {
    Future<TestContext> startAsked(WidgetTester tester, List<Account> people, {Size phone = _phone}) async {
      final ctx = TestContext(tester, const {'GET /System/Info/Public': _info});
      final accounts = AccountStore(ctx.platform.store, use: DeviceUse.carried);
      for (final person in people) {
        await accounts.signIn(person, address: Uri.parse('http://server'), proof: Proof.password);
        await accounts.update(person, (known) => known.copyWith(pin: () => person.pin));
      }
      DevicePreferences(ctx.platform.store, use: DeviceUse.carried).isAskingWho.value = true;
      await ctx.start(isSignedIn: false, phone: phone, edges: _edges);
      expect(find.byType(PeopleScreen), findsOneWidget);
      return ctx;
    }

    final seven = [
      for (final (index, name) in ['Zed', 'Amy', 'Tom', 'Kim', 'Bartholomew the Third', 'Lou', 'Max'].indexed)
        _newAccount('u$index', name, pin: index == 2 ? '1234' : null),
    ];

    for (final phone in const [Size(320, 568), _phone, Size(844, 390), Size(820, 1180)]) {
      testWidgets('all faces are on a screen of ${phone.width} by ${phone.height}', (tester) async {
        final ctx = await startAsked(tester, seven, phone: phone);
        await ctx.shoot('watching_${phone.width.toInt()}');

        for (final element in find.byType(Face).evaluate()) {
          final face = tester.getRect(find.byWidget(element.widget));
          expect(face.left, greaterThanOrEqualTo(0));
          expect(face.right, lessThanOrEqualTo(phone.width));
        }
        expect(find.byType(Face), findsNWidgets(7));
        expectTargets(tester);
        await ctx.finish();
      });
    }

    testWidgets('a tap goes in, and asks for a PIN where there is one', (tester) async {
      final ctx = await startAsked(tester, seven);
      await ctx.tap('Tom');
      expect(find.byType(PinScreen), findsOneWidget);
      await ctx.back();

      await ctx.tap('Amy');

      expect(ctx.services.accounts.active.value?.userName, 'Amy');
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a finger that stays opens what can be done with someone', (tester) async {
      final ctx = await startAsked(tester, seven);

      await ctx.fingers.hold(tester.getCenter(find.text('Amy')));
      await ctx.settle();

      expect(find.text('Set a PIN'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('the arrows reach every face and the button', (tester) async {
      final ctx = await startAsked(tester, seven.take(4).toList());
      bool isOn(String name) =>
          tester.widgetList<Face>(find.byType(Face)).any((face) => face.isFocused && face.name == name);
      await ctx.press([up]);
      expect(isOn('Kim'), isFalse);

      await ctx.press([left]);
      final seen = [
        for (final name in ['Zed', 'Amy', 'Tom', 'Kim']) isOn(name),
      ];
      expect(seen.where((isOn) => isOn), hasLength(1));
      await ctx.press([down, down]);
      expect(tester.widget<BroadButton>(find.widgetWithText(BroadButton, 'Add someone')).isFocused, isTrue);
      await ctx.press([up, up]);
      await ctx.press([select]);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('managing opens the same with a tap, and lets nobody out', (tester) async {
      final ctx = await _start(tester, isSignedIn: true);
      final accounts = ctx.services.accounts;
      await accounts.update(accounts.all.value.single, (known) => known.copyWith(pin: () => '1234'));
      final session = ctx.session;
      unawaited(managePeople(tester.element(find.byType(HomeShell))));
      await ctx.settle();
      await ctx.shoot('managing');
      expect(find.text('Manage people'), findsOneWidget);
      expect(ctx.session, session);

      await ctx.tap('Zed');

      expect(find.text('Change PIN'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('large texts', () {
    testWidgets('are whole on every page', (tester) async {
      final ctx = await _start(tester, textScale: 2);
      await ctx.shoot('large_servers');
      await ctx.tap('Home');
      await ctx.shoot('large_people');
      await ctx.tap('Zed');
      await ctx.openKeyboard();
      await ctx.shoot('large_password');
      await ctx.back();
      await tester.ensureVisible(find.text('Add someone'));
      await ctx.settle();
      await ctx.tap('Add someone');
      tester.view.resetViewInsets();
      await ctx.settle();
      await ctx.shoot('large_form');
      await tester.ensureVisible(find.text('Use a device that is signed in'));
      await ctx.settle();
      await ctx.tap('Use a device that is signed in');
      await ctx.shoot('large_code');
      expect(tester.takeException(), isNull);
      await ctx.finish();
    });
  });

  testWidgets('a window of a computer has these pages where it is narrow, and the others with more room', (
    tester,
  ) async {
    final ctx = TestContext(
      tester,
      {
        'GET /System/Info/Public': _info,
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Initiate': {'Code': '482913', 'Secret': 'x'},
        'GET /QuickConnect/Connect': {'Authenticated': false},
        'GET /Users/Public': [_zed],
      },
      nearby: const [_home],
    );
    await ctx.start(isSignedIn: false, window: const Size(480, 700));
    await ctx.press([up, select]);
    expect(find.byType(SignInByHand), findsOneWidget);
    await ctx.shoot('narrow_window');

    tester.view.physicalSize = const Size(1280, 800);
    await ctx.settle();

    expect(find.byType(SignInByHand), findsNothing);
    expect(find.text('Quick Connect'), findsOneWidget);
    await ctx.finish();
  });
}
