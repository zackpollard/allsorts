import 'dart:async';

import 'package:client/components/avatar.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/panel.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/components/playing_strip.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/way_back.dart';
import 'package:client/icons.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/screens/settings/approve_device_screen.dart';
import 'package:client/screens/settings/settings_view.dart';
import 'package:client/screens/sign_in_by_hand.dart';
import 'package:client/screens/sign_in_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _smallPhone = Size(360, 640);
const _lying = Size(844, 390);
const _tablet = Size(820, 1180);

const _amy = ('u2', 'Amy', null);
const _tom = ('u3', 'Tom', '1234');

void main() {
  final sheet = find.byType(Panel);
  Finder onSheet(String text) => find.descendant(of: sheet, matching: find.text(text));
  Finder face(String name) => find.ancestor(of: onSheet(name), matching: find.byType(Column)).first;

  /// Zed is here, and the [others] are signed in as well, on another server if it says which.
  Future<TestContext> open(
    WidgetTester tester, {
    List<(String, String, String?)> others = const [],
    String server = 's1',
    String? ownPin,
    Size? phone = _phone,
    Size? window,
    EdgeInsets edges = EdgeInsets.zero,
    double textScale = 1,
    Map<String, Object?> answers = const {},
  }) async {
    final ctx = TestContext(tester, {...MusicServer(songs: 3).all(), 'GET /QuickConnect/Enabled': true, ...answers});
    final store = AccountStore(ctx.platform.store, use: phone == null ? DeviceUse.shared : DeviceUse.carried);
    for (final (id, name, pin) in [...others, ('u1', 'Zed', ownPin)]) {
      await store.signIn(
        Account(
          serverId: name == 'Zed' ? 's1' : server,
          serverName: name == 'Zed' ? 'Home' : 'Summer house',
          userId: id,
          userName: name,
          token: 'token-$id',
        ),
        address: Uri.parse('http://server'),
      );
      await store.update(store.active.value!, (known) => known.copyWith(pin: () => pin));
    }
    await ctx.start(isSignedIn: false, phone: phone, window: window, edges: edges, textScale: textScale);
    return ctx;
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settleMessages();
    await ctx.settle();
  }

  /// What the bar says of who is watching.
  String personIn(WidgetTester tester) => tester.widget<PlacesBar>(find.byType(PlacesBar)).places.last.label;

  Future<void> openSheet(TestContext ctx) => tap(ctx, find.text(personIn(ctx.tester)).last);

  Future<void> type(TestContext ctx, String pin) async {
    for (final digit in pin.split('')) {
      await ctx.fingers.tap(ctx.tester.getCenter(onSheet(digit).last));
      await ctx.tester.pump();
    }
    await ctx.settle();
  }

  List<String> optionsIn(WidgetTester tester) => [
    for (final option in tester.widget<OptionList<VoidCallback>>(find.byType(OptionList<VoidCallback>)).options)
      option.label,
  ];

  group('the sheet under the face', () {
    testWidgets('has what is about one person, and the way to add another', (tester) async {
      final ctx = await open(
        tester,
        answers: {
          'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': <String, Object?>{}},
        },
      );
      await openSheet(ctx);

      expect(onSheet('Zed'), findsOneWidget);
      expect(optionsIn(tester), ['Play on another device', 'Sign in a TV', "Don't note what I watch", 'Add someone']);
      expect(find.text("Who's watching?"), findsNothing);
      expectTargets(tester);
      await tap(ctx, onSheet('Add someone'));

      expect(find.byType(SignInByHand), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('still does what is chosen when the server turns out to be away while it is open', (tester) async {
      final ctx = await open(tester, others: [_amy]);
      final kept = {...ctx.platform.store.values};
      await ctx.finish();
      for (final (choose, page) in [
        ((TestContext ctx) => tap(ctx, face('Add')), SignInByHand),
        ((ctx) => tap(ctx, find.descendant(of: sheet, matching: find.byIcon(AppIcons.settings))), SettingsView),
        ((ctx) => tap(ctx, onSheet('Manage')), PeopleScreen),
      ]) {
        final views = Completer<Object?>();
        final away = TestContext(tester, {
          'GET /UserViews': (ApiRequest _) => views.future,
          'GET /System/Info/Public': {
            'Id': 's1',
            'ServerName': 'Home',
            'Version': '12.4.0',
            'StartupWizardCompleted': true,
          },
        });
        away.platform.store.values.addAll(kept);
        await away.start(isSignedIn: false, phone: _phone);
        await openSheet(away);

        views.completeError(const ServerUnreachable(''));
        await away.settle();
        expect(find.byType(PlacesBar), findsNothing);
        await choose(away);

        expect(sheet, findsNothing);
        expect(find.byType(page), findsOneWidget);
        await away.finish();
      }
    });

    testWidgets('has everyone at its foot, whoever has a PIN with a lock, and is whole on every screen', (
      tester,
    ) async {
      for (final (size, textScale) in [(_phone, 1.0), (_smallPhone, 2.0), (_lying, 1.0), (_tablet, 1.0)]) {
        final ctx = await open(tester, others: [_amy, _tom], phone: size, textScale: textScale);
        size == _tablet ? await tap(ctx, find.byType(OwnAvatar)) : await openSheet(ctx);

        for (final name in ['Amy', 'Tom', 'Add']) {
          expect(onSheet(name).hitTestable(), findsOneWidget, reason: '$name, $size');
        }
        expect(find.descendant(of: face('Tom'), matching: find.byIcon(AppIcons.lock)), findsOneWidget);
        expect(find.descendant(of: face('Amy'), matching: find.byIcon(AppIcons.lock)), findsNothing);
        expectTargets(tester);
        expect(tester.takeException(), isNull);
        await ctx.finish();
      }
    });

    testWidgets('has everyone first where a page is low or texts are large, and everything else can be scrolled to', (
      tester,
    ) async {
      const lying = EdgeInsets.only(left: 59, right: 59, bottom: 21);
      const upright = EdgeInsets.only(top: 24, bottom: 24);
      for (final server in ['s1', 's2']) {
        for (final (size, edges, textScale) in [
          (_lying, lying, 1.0),
          (_lying, lying, 1.2),
          (_lying, lying, 1.3),
          (_lying, lying, 2.0),
          (const Size(667, 375), EdgeInsets.zero, 2.0),
          (_smallPhone, upright, 2.0),
        ]) {
          final ctx = await open(
            tester,
            others: [_amy, _tom],
            server: server,
            phone: size,
            edges: edges,
            textScale: textScale,
            answers: {
              'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': <String, Object?>{}},
            },
          );
          await openSheet(ctx);
          final where = '$size, $textScale, $server';
          expect(tester.takeException(), isNull, reason: where);
          for (final name in ['Amy', 'Tom', 'Add']) {
            expect(onSheet(name).hitTestable(), findsOneWidget, reason: '$name, $where');
          }
          expect(onSheet('Play on another device').hitTestable(), findsOneWidget, reason: where);

          final list = tester.getCenter(onSheet('Play on another device'));
          for (final name in ['Sign in a TV', "Don't note what I watch", 'Manage people']) {
            for (var i = 0; i < 5 && onSheet(name).hitTestable().evaluate().isEmpty; i++) {
              await ctx.fingers.pull(list, list - const Offset(0, 90));
              await ctx.settle();
            }
            expect(onSheet(name).hitTestable(), findsOneWidget, reason: '$name, $where');
          }
          expectTargets(tester);
          await tap(ctx, onSheet('Manage people'));
          expect(find.byType(PeopleScreen), findsOneWidget, reason: where);
          await ctx.finish();
        }
      }
    });

    testWidgets('takes the other form when the phone is turned under it', (tester) async {
      final ctx = await open(tester, others: [_amy]);
      await openSheet(ctx);

      for (final (size, isInOne) in [(_lying, true), (_phone, false)]) {
        tester.view.physicalSize = size;
        await ctx.settle();

        expect(tester.takeException(), isNull);
        expect(onSheet('Manage people'), isInOne ? findsOneWidget : findsNothing);
        expect(onSheet('Amy').hitTestable(), findsOneWidget);
      }
      await tap(ctx, face('Amy'));
      expect(personIn(tester), 'Amy');
      await ctx.finish();
    });

    testWidgets('lets seven people scroll by', (tester) async {
      final ctx = await open(tester, others: [for (var i = 2; i < 8; i++) ('u$i', 'Person $i', null)]);
      await openSheet(ctx);
      expect(onSheet('Add').hitTestable(), findsNothing);

      final row = tester.getCenter(face('Person 3'));
      await ctx.fingers.pull(row + const Offset(120, 0), row - const Offset(200, 0));
      await ctx.settle();
      await ctx.fingers.pull(row + const Offset(120, 0), row - const Offset(200, 0));
      await ctx.settle();

      expect(onSheet('Add').hitTestable(), findsOneWidget);
      await tap(ctx, face('Person 7'));
      expect(personIn(tester), 'Person 7');
      await ctx.finish();
    });

    testWidgets('changes the person with the second tap, and the bar with it', (tester) async {
      final ctx = await open(tester, others: [_amy]);
      await openSheet(ctx);

      await tap(ctx, face('Amy'));

      expect(sheet, findsNothing);
      expect(personIn(tester), 'Amy');
      expect(ctx.session.account.userName, 'Amy');
      await openSheet(ctx);
      expect(find.descendant(of: sheet, matching: find.byType(Avatar)), findsNWidgets(2));
      await ctx.finish();
    });

    testWidgets('closes for whoever is there already, without their PIN', (tester) async {
      final ctx = await open(tester, others: [_amy], ownPin: '1234');
      final session = ctx.session;
      await openSheet(ctx);

      await tap(ctx, onSheet('Zed').last);

      expect(sheet, findsNothing);
      expect(ctx.session, session);
      await ctx.finish();
    });

    testWidgets('leads to signing in again for whom the server has signed out', (tester) async {
      final ctx = await open(
        tester,
        others: [_amy],
        answers: {
          'GET /System/Info/Public': {
            'Id': 's1',
            'ServerName': 'Home',
            'Version': '12.4.0',
            'StartupWizardCompleted': true,
          },
          'GET /Users/Public': <Object?>[],
        },
      );
      await ctx.services.accounts.expire('token-u2');
      await openSheet(ctx);
      expect(onSheet('Signed out'), findsOneWidget);

      await tap(ctx, face('Amy'));

      expect(find.byType(SignInScreen), findsOneWidget);
      expect(ctx.session.account.userName, 'Zed');
      await ctx.finish();
    });

    testWidgets('stops noting what somebody watches, and the bar says so', (tester) async {
      final ctx = await open(
        tester,
        answers: {
          'GET /Users/Me': {'Id': 'u1', 'Name': 'Zed', 'Policy': <String, Object?>{}},
        },
      );
      final sign = find.descendant(of: find.byType(PlacesBar), matching: find.byIcon(AppIcons.visibilityOff));
      expect(sign, findsNothing);
      await openSheet(ctx);

      await tap(ctx, onSheet("Don't note what I watch"));

      expect(ctx.session.player.isUnnoted.value, isTrue);
      expect(sign, findsOneWidget);
      expect(find.bySemanticsLabel("Zed, Don't note what I watch"), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leads to all people and back, and whoever has a PIN stays signed in for it', (tester) async {
      for (final pin in [null, '1234']) {
        final ctx = await open(tester, others: [_amy], ownPin: pin);
        await openSheet(ctx);
        await tap(ctx, onSheet('Manage'));

        expect(find.byType(PeopleScreen), findsOneWidget);
        expect(ctx.services.accounts.active.value?.userName, 'Zed');
        await ctx.back();
        expect(find.byType(HomeShell), findsOneWidget);
        await ctx.finish();
      }
    });

    testWidgets('leads to the settings, and to signing in a TV', (tester) async {
      final ctx = await open(tester);
      await openSheet(ctx);
      await tap(ctx, find.descendant(of: sheet, matching: find.byIcon(AppIcons.settings)));
      expect(find.byType(SettingsView), findsOneWidget);
      expectTargets(tester);
      await tap(ctx, find.byType(BackArrow));
      expect(sheet, findsNothing);

      await openSheet(ctx);
      await tap(ctx, onSheet('Sign in a TV'));

      expect(find.byType(ApproveDeviceScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says what a TV can be signed in with', (tester) async {
      final ctx = await open(tester);
      await openSheet(ctx);
      expect(onSheet('With the six digits it shows'), findsOneWidget);
      await ctx.back();

      ctx.platform.codeReader = FakeCodeReader();
      await openSheet(ctx);
      expect(onSheet('With the camera, or the six digits it shows'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says why no TV can be signed in', (tester) async {
      for (final (answer, title) in [
        (false, 'Quick Connect is turned off'),
        (const RequestRejected(500, '/QuickConnect/Enabled'), 'Something went wrong'),
      ]) {
        final ctx = await open(tester, answers: {'GET /QuickConnect/Enabled': answer});
        await openSheet(ctx);
        await tap(ctx, onSheet('Sign in a TV'));

        expect(find.byType(ApproveDeviceScreen), findsNothing);
        expect(find.text(title), findsOneWidget);
        await ctx.finish();
      }
    });
  });

  group('a PIN', () {
    testWidgets('is asked for on the same sheet until it is right', (tester) async {
      final ctx = await open(tester, others: [_tom]);
      await openSheet(ctx);

      await tap(ctx, face('Tom'));
      expect(onSheet('PIN for Tom'), findsOneWidget);
      expectTargets(tester);
      await type(ctx, '1235');
      expect(onSheet("That's not the right PIN"), findsOneWidget);
      expect(ctx.session.account.userName, 'Zed');
      await type(ctx, '1234');

      expect(sheet, findsNothing);
      expect(personIn(tester), 'Tom');
      await ctx.back();
      expect(ctx.session.account.userName, 'Tom');
      expect(personIn(tester), 'Tom');
      await ctx.finish();
    });

    testWidgets('fits every screen', (tester) async {
      const upright = EdgeInsets.only(top: 47, bottom: 34);
      const lying = EdgeInsets.only(left: 59, right: 59, bottom: 21);
      for (final (size, edges, textScale) in [
        (_phone, upright, 1.0),
        (_smallPhone, upright, 1.0),
        (_smallPhone, upright, 2.0),
        (_lying, lying, 1.0),
      ]) {
        final ctx = await open(tester, others: [_tom], phone: size, edges: edges, textScale: textScale);
        await openSheet(ctx);
        await tap(ctx, face('Tom'));

        final lastKey = tester.getRect(find.ancestor(of: onSheet('0'), matching: find.byType(Pressable)));
        final inSight = tester.getRect(find.ancestor(of: onSheet('0'), matching: find.byType(Scrollable)));
        expect(lastKey.bottom, lessThanOrEqualTo(size.height - edges.bottom), reason: '$size, $textScale');
        expect(lastKey.bottom, lessThanOrEqualTo(inSight.bottom), reason: '$size, $textScale');
        expect(tester.takeException(), isNull);
        await ctx.finish();
      }
    });

    testWidgets('that is not entered leads back to the faces, and to the page of whoever is there', (tester) async {
      final ctx = await open(tester, others: [_tom]);
      final session = ctx.session;
      for (final leave in <Future<void> Function()>[
        ctx.back,
        () => tap(ctx, find.bySemanticsLabel('Back')),
        // On the bar, which lies behind it.
        () async {
          await ctx.fingers.tap(const Offset(40, 60));
          await ctx.settleMessages();
          await ctx.settle();
        },
      ]) {
        await openSheet(ctx);
        await tap(ctx, face('Tom'));
        await type(ctx, '123');

        await leave();

        expect(onSheet('PIN for Tom'), findsNothing);
        expect(onSheet("Who's watching?"), findsOneWidget);
        await ctx.back();
        expect(sheet, findsNothing);
        expect(ctx.session, session);
        expect(personIn(tester), 'Zed');
      }
      await ctx.finish();
    });

    testWidgets('is not what someone finds who picks the phone up again, but the question of who they are', (
      tester,
    ) async {
      final ctx = await open(tester, others: [_tom], ownPin: '4321');
      ctx.services.preferences.isAskingWho.value = true;
      await openSheet(ctx);
      await tap(ctx, face('Tom'));
      await type(ctx, '123');

      hideApp(tester);
      await tester.pump(visitLimit);
      showApp(tester);
      await ctx.settle();

      expect(find.byType(PeopleScreen), findsOneWidget);
      expect(sheet, findsNothing);
      expect(find.byType(HomeShell), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('music goes on until somebody else is there, and nothing of it is left for them', (tester) async {
    final ctx = await open(tester, others: [_tom]);
    await ctx.playSongs(3);
    await ctx.back();
    final player = ctx.session.player;
    await openSheet(ctx);
    await tap(ctx, face('Tom'));
    await type(ctx, '9999');
    expect(player.playback.state.value.phase, PlaybackPhase.playing);

    await type(ctx, '1234');

    expect(personIn(tester), 'Tom');
    expect(find.byType(PlayingStrip), findsNothing);
    expect(ctx.session.player.isIdle, isTrue);
    expect(player.playback.state.value.phase, isNot(PlaybackPhase.playing));
    await ctx.finish();
  });

  group('at a desk', () {
    const window = Size(1280, 800);

    testWidgets('the keys begin at somebody else, and reach everything in the panel', (tester) async {
      final ctx = await open(tester, others: [_amy, _tom], phone: null, window: window);
      // Where everyone uses the same device, it asks who is there first.
      await ctx.press([select]);
      await ctx.press([up, left, left, select]);
      expect(sheet, findsOneWidget);

      bool isOn(String label) => tester
          .widgetList<ButtonRow>(find.descendant(of: sheet, matching: find.byType(ButtonRow)))
          .any((row) => row.actions.single.label == label && row.focusNode!.hasFocus);
      await ctx.press([up]);
      expect(isOn('Manage'), isTrue);
      await ctx.press([up, up, up, up]);
      expect(isOn('Settings'), isTrue);
      await ctx.press([down, down, down, down, down, select]);

      expect(ctx.session.account.userName, 'Amy');
      await ctx.finish();
    });

    testWidgets('the keys bring everything into sight in a low window', (tester) async {
      final ctx = await open(tester, others: [_amy, _tom], phone: null, window: const Size(800, 340));
      await ctx.press([select]);
      await openSheet(ctx);
      final lines = tester.widgetList<OptionRow>(find.descendant(of: sheet, matching: find.byType(OptionRow)));

      for (final line in [...lines]) {
        await ctx.press([down]);
        final lit = tester.widgetList<OptionRow>(find.byType(OptionRow)).singleWhere((row) => row.isFocused);
        expect(lit.option.label, line.option.label);
        expect(onSheet(line.option.label).hitTestable(), findsOneWidget);
      }
      await ctx.press([for (final _ in lines) up]);
      expect(onSheet('Amy').hitTestable(), findsOneWidget);
      await ctx.press([select]);

      expect(ctx.session.account.userName, 'Amy');
      await ctx.finish();
    });
  });
}
