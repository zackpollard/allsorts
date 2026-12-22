import 'dart:async';

import 'package:client/components/card_row.dart';
import 'package:client/screens/connect_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/screens/pin_screen.dart';
import 'package:client/screens/sign_in_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

Account _newAccount(String id, String name, {String? pin}) => Account(
  serverId: 's1',
  serverName: 'Home',
  baseUrl: Uri.parse('http://server'),
  userId: id,
  userName: name,
  token: 'token-$id',
  pin: pin,
);

Future<TestContext> _start(WidgetTester tester, List<Account> accounts, {bool isAskingWho = true}) async {
  final ctx = TestContext(tester, const {'GET /Users/Me': <String, Object?>{}, 'POST /Sessions/Logout': 204});
  final store = AccountStore(ctx.platform.store);
  for (final account in accounts) {
    await store.signIn(account);
    await store.update(account, (known) => known.copyWith(pin: () => account.pin));
  }
  DevicePreferences(ctx.platform.store).isAskingWho.value = isAskingWho;
  await ctx.start(isSignedIn: false);
  return ctx;
}

Future<void> _typePin(WidgetTester tester, TestContext ctx, String pin) async {
  for (final digit in pin.split('')) {
    await tester.sendKeyEvent(LogicalKeyboardKey(digit.codeUnitAt(0)), character: digit);
  }
  await ctx.settle();
}

void main() {
  testWidgets('one person never sees the question', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed')]);

    expect(find.byType(PeopleScreen), findsNothing);
    expect(find.byType(HomeShell), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('several people are asked, starting at the last one', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')]);
    expect(find.byType(PeopleScreen), findsOneWidget);
    await ctx.shoot('people');

    await ctx.press([left, select]);

    expect(ctx.services.accounts.active.value?.userName, 'Zed');
    expect(find.byType(HomeShell), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('several people are not asked when that is turned off', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')], isAskingWho: false);

    expect(ctx.services.accounts.active.value?.userName, 'Amy');
    expect(find.byType(HomeShell), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the profile in the top bar switches to someone else', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')], isAskingWho: false);

    await ctx.press([up, left, left, select]);
    expect(find.text('Manage people'), findsOneWidget);
    await ctx.press([select]);

    expect(ctx.services.accounts.active.value?.userName, 'Zed');
    expect(find.byType(HomeShell), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('someone can be added from the top bar', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed')]);

    await ctx.press([up, left, left, select, select]);

    expect(find.byType(ConnectScreen), findsOneWidget);
    expect(find.text('Home'), findsWidgets);
    await ctx.finish();
  });

  testWidgets('a PIN keeps a profile closed until it is right', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
    await ctx.press([select]);
    expect(find.byType(PinScreen), findsOneWidget);

    await _typePin(tester, ctx, '1111');
    expect(find.text("That's not the right PIN"), findsOneWidget);
    expect(ctx.services.accounts.active.value, isNull);
    await _typePin(tester, ctx, '1234');

    expect(ctx.services.accounts.active.value?.userName, 'Zed');
    await ctx.finish();
  });

  group('signing in from the profile menu', () {
    const publicPerson = {'Id': 'u1', 'Name': 'Zed', 'HasPassword': false};
    const signedIn = {
      'User': {'Id': 'u1', 'Name': 'Zed'},
      'AccessToken': 't2',
    };
    const info = {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true};

    /// Amy is watching, and someone picks Zed from the list of the server.
    Future<TestContext> pickZed(WidgetTester tester, Object answer) async {
      final ctx = await _start(tester, [
        _newAccount('u1', 'Zed', pin: '1234'),
        _newAccount('u2', 'Amy'),
      ], isAskingWho: false);
      ctx.server.answers.addAll({
        'GET /System/Info/Public': info,
        'GET /Users/Public': [publicPerson],
        'GET /QuickConnect/Enabled': false,
        'POST /Users/AuthenticateByName': answer,
      });
      await ctx.press([up, left, left, select]);
      await ctx.press([down, select]);
      await ctx.press([select]);
      expect(find.byType(SignInScreen), findsOneWidget);
      await ctx.press([select]);
      return ctx;
    }

    testWidgets('does not get around a PIN when there is no password', (tester) async {
      final ctx = await pickZed(tester, signedIn);

      expect(ctx.services.accounts.active.value, isNull);
      expect(find.byType(PeopleScreen), findsOneWidget);
      await ctx.press([select]);
      expect(find.byType(PinScreen), findsOneWidget);
      await _typePin(tester, ctx, '1234');

      expect(ctx.services.accounts.active.value?.token, 't2');
      await ctx.finish();
    });

    testWidgets('leaves whoever is watching alone after going back', (tester) async {
      final held = Completer<Object?>();
      final ctx = await pickZed(tester, held);

      await ctx.back();
      held.complete(signedIn);
      await ctx.settle();

      expect(ctx.services.accounts.active.value?.userName, 'Amy');
      await ctx.finish();
    });
  });

  testWidgets('a PIN is set by entering it twice, and removed by entering it once', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')]);

    await ctx.press([down, select]);
    await _typePin(tester, ctx, '1234');
    await _typePin(tester, ctx, '1234');
    expect(ctx.services.accounts.all.value.last.pin, '1234');

    await ctx.press([right, select]);
    await _typePin(tester, ctx, '1234');

    expect(ctx.services.accounts.all.value.last.pin, isNull);
    await ctx.finish();
  });

  testWidgets('removing someone signs them out on the server and keeps the others', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')]);

    await ctx.press([down, right, select, right, select]);
    expect(ctx.services.accounts.all.value, hasLength(2));
    await ctx.press([select, select]);

    expect(ctx.services.accounts.all.value.single.userName, 'Zed');
    expect(ctx.server.to('/Sessions/Logout').single.headers['Authorization'], contains('token-u2'));
    expect(find.byType(CardRow), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('removing someone with a PIN takes their PIN', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy', pin: '1234')]);

    await ctx.press([down, right, right, select]);
    expect(find.byType(PinScreen), findsOneWidget);
    await ctx.back();
    expect(ctx.services.accounts.all.value, hasLength(2));

    await ctx.press([select]);
    await _typePin(tester, ctx, '1234');

    expect(ctx.services.accounts.all.value.single.userName, 'Zed');
    await ctx.finish();
  });

  testWidgets('someone the server has signed out can be removed without their PIN', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy', pin: '1234')]);
    await ctx.services.accounts.expire('token-u2');

    await ctx.press([down, right, right, select, select]);

    expect(ctx.services.accounts.all.value.single.userName, 'Zed');
    await ctx.finish();
  });

  testWidgets('someone stays signed in when the server only refuses one request', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed')]);

    await ctx.services.checkSignIn('token-u1');
    await ctx.settle();

    expect(ctx.services.accounts.active.value?.userName, 'Zed');
    await ctx.finish();
  });

  testWidgets('someone the server has signed out stays on the list', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed')]);
    ctx.server.answers['GET /Users/Me'] = 401;

    await ctx.services.checkSignIn('token-u1');
    await ctx.settle();

    expect(ctx.services.accounts.all.value.single.isSignedOut, isTrue);
    expect(find.text('Signed out'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a new name from the server is kept', (tester) async {
    final ctx = TestContext(tester, const {
      'GET /Users/Me': {'Id': 'u1', 'Name': 'Zoe', 'PrimaryImageTag': 'x'},
    });
    await ctx.start();

    expect(ctx.services.accounts.all.value.single.userName, 'Zoe');
    expect(ctx.services.accounts.all.value.single.imageTag, 'x');
    await ctx.finish();
  });

  testWidgets('a long row of libraries follows the highlight', (tester) async {
    final ctx = TestContext(tester, {
      'GET /UserViews': newPage([
        for (var i = 0; i < 14; i++)
          {'Id': 'v$i', 'Name': 'Library number $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
      ]),
    });
    await ctx.start();

    await ctx.press([up, for (var i = 0; i < 14; i++) right]);

    await ctx.shoot('top_bar');
    final last = tester.getRect(find.text('Library number 13'));
    expect(last.left, greaterThan(0));
    expect(last.right, lessThan(tester.view.physicalSize.width / tester.view.devicePixelRatio));
    await ctx.finish();
  });
}
