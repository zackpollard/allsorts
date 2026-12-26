import 'dart:async';

import 'package:client/constants.dart';
import 'package:client/components/avatar.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/card_row.dart';
import 'package:client/components/reading_page.dart';
import 'package:client/icons.dart';
import 'package:client/platform/platform.dart';
import 'package:client/scope.dart';
import 'package:client/screens/connect_screen.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/library_view.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/screens/pin_screen.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/screen_corner.dart';
import 'package:client/screens/screensaver.dart';
import 'package:client/screens/sign_in_screen.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart' show newChannel;
import 'music_server.dart';
import 'test_mouse.dart';

Account _newAccount(String id, String name, {String? pin, String server = 's1'}) =>
    Account(serverId: server, serverName: 'Home', userId: id, userName: name, token: 'token-$id', pin: pin);

Future<TestContext> _start(WidgetTester tester, List<Account> accounts, {bool isAskingWho = true, Size? window}) async {
  final ctx = TestContext(tester, const {'GET /Users/Me': <String, Object?>{}, 'POST /Sessions/Logout': 204});
  final store = AccountStore(ctx.platform.store);
  for (final account in accounts) {
    await store.signIn(account, address: Uri.parse('http://server'));
    await store.update(account, (known) => known.copyWith(pin: () => account.pin));
  }
  DevicePreferences(ctx.platform.store).isAskingWho.value = isAskingWho;
  await ctx.start(isSignedIn: false, window: window);
  return ctx;
}

Future<void> _tapPin(TestContext ctx) async {
  for (final digit in ['1', '2', '3', '4']) {
    await ctx.fingers.tap(ctx.tester.getCenter(find.text(digit)));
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

  testWidgets('several people fit the smallest window, with their menus', (tester) async {
    const window = Size(640, 360);
    final ctx = await _start(tester, [
      _newAccount('u1', 'Zed'),
      _newAccount('u2', 'Ann', server: 's2'),
    ], window: window);

    expect(tester.getRect(find.text("Who's watching?")).top, greaterThanOrEqualTo(0));
    expect(tester.getRect(find.text('Ann')).bottom, lessThan(window.height));

    await tester.tap(find.text('Ann'), buttons: kSecondaryButton);
    await ctx.settle();

    expect(find.text('Set a PIN').hitTestable(), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the last one of many people is in sight in a low window', (tester) async {
    const window = Size(640, 360);
    const names = ['Zed', 'Ann', 'Bea', 'Cal', 'Dan', 'Eve', 'Fay', 'Gus', 'Hal', 'Ivy', 'Jan', 'Kim'];
    final ctx = await _start(tester, [for (final name in names) _newAccount(name, name)], window: window);

    expect(tester.getRect(find.text('Kim')).bottom, lessThanOrEqualTo(window.height));
    await ctx.shoot('many people');
    await ctx.finish();
  });

  group('coming back to the TV', () {
    /// The app was out of sight for [away].
    Future<void> returnAfter(WidgetTester tester, TestContext ctx, Duration away) async {
      hideApp(tester);
      await ctx.settle(away);
      showApp(tester);
      await tester.pump();
    }

    Future<void> pressOnPhone(TestContext ctx, String name, [Map<String, String> arguments = const {}]) async {
      // This server never says anything, so the line to it is opened again and again.
      while (!ctx.socket.isOpen) {
        await ctx.settle();
      }
      ctx.socket.emit(SessionMessageType.generalCommand, {'Name': name, 'Arguments': arguments});
      await ctx.settle();
    }

    testWidgets('finds the only person still there, without a question', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed')]);
      await ctx.press([down, select]);

      await returnAfter(tester, ctx, const Duration(hours: 3));

      expect(find.byType(DetailsScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('asks several people who it is', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')]);
      await ctx.press([select]);

      await returnAfter(tester, ctx, const Duration(minutes: 5));
      expect(find.byType(HomeShell), findsOneWidget);
      await returnAfter(tester, ctx, const Duration(minutes: 11));

      expect(find.byType(PeopleScreen), findsOneWidget);
      expect(find.byType(HomeShell), findsNothing);
      await ctx.finish();
    });

    testWidgets('takes the PIN of whoever has one, and plays nothing before that', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      await ctx.play(newFilm(1));
      expect(find.byType(PlayerScreen), findsOneWidget);

      await returnAfter(tester, ctx, const Duration(minutes: 2));

      expect(find.byType(PeopleScreen), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.settle();
      expect(ctx.platform.player.sessions, hasLength(1));
      await ctx.finish();
    });

    testWidgets('takes the PIN after the screensaver too, whatever key ends it', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      await ctx.play(newFilm(1));
      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);
      final played = [...ctx.platform.player.sessions.single.log];
      await ctx.settle(const Duration(minutes: 30));
      expect(find.byType(Screensaver), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pump();

      expect(find.byType(PeopleScreen), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(
        ctx.platform.player.sessions.single.log.where((entry) => entry == 'play'),
        hasLength(played.where((entry) => entry == 'play').length),
      );
      await ctx.finish();
    });

    testWidgets('takes the PIN when it is Back that ends the screensaver', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      await ctx.settle(const Duration(minutes: 30));

      await ctx.back();

      expect(find.byType(PeopleScreen), findsOneWidget);
      expect(ctx.platform.exits, 0);
      await ctx.finish();
    });

    testWidgets('takes the PIN also where there is no screensaver', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      ctx.services.preferences.screensaver.value = ScreensaverKind.off;
      await ctx.press([select]);
      await ctx.type('1234');
      await ctx.settle(const Duration(minutes: 30));

      await ctx.press([select]);

      expect(find.byType(PeopleScreen), findsOneWidget);
      await ctx.finish();
    });

    for (final (name, arguments) in [
      ('MoveDown', const <String, String>{}),
      ('Back', const <String, String>{}),
      ('GoToSettings', const <String, String>{}),
      ('SendString', {'String': 'harbour'}),
    ]) {
      testWidgets('takes the PIN when it is $name from a phone', (tester) async {
        final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
        await ctx.press([select]);
        await ctx.type('1234');
        await ctx.settle(const Duration(minutes: 30));

        await pressOnPhone(ctx, name, arguments);

        expect(find.byType(PeopleScreen), findsOneWidget);
        expect(find.byType(HomeShell), findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('takes no PIN from someone who was busy on a phone', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      for (var i = 0; i < 3; i++) {
        await ctx.settle(const Duration(minutes: 4));
        await pressOnPhone(ctx, 'MoveDown');
      }

      await ctx.press([down]);

      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('takes no PIN right after a long film', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      await ctx.play(newFilm(1));
      await ctx.settle(const Duration(hours: 2));
      await ctx.session.player.stop();
      await ctx.settle();

      await ctx.press([down]);

      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('asks for a PIN during the last of several videos that ran on for hours', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      for (var i = 0; i < 3; i++) {
        await ctx.play(newFilm(1));
        await ctx.settle(const Duration(minutes: 90));
        ctx.platform.player.sessions.last.sink.add(const PlayerEnded());
        await ctx.settle();
      }
      await ctx.play(newFilm(1));

      await ctx.press([down]);

      expect(find.byType(PeopleScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('takes no PIN from someone with music on', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      final song = newFilm(1, extra: {'Type': 'Audio', 'MediaType': 'Audio'});
      ctx.server.answers['GET /Items/m1'] = song;
      await ctx.play(song);
      await ctx.settle(const Duration(minutes: 30));
      expect(find.byType(Screensaver), findsOneWidget);

      await ctx.press([select]);

      expect(find.byType(PeopleScreen), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('OK pressed twice on a person opens nothing on their home screen', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')]);

    await tester.sendKeyEvent(select);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(CardRow), findsWidgets);
    await tester.sendKeyEvent(select);
    await ctx.settle();

    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.byType(DetailsScreen), findsNothing);
    await ctx.finish();
  });

  testWidgets('a PIN typed quickly is taken, and so is the same once more', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')]);
    await ctx.press([down, select]);

    for (var press = 0; press < 2 * pinLength; press++) {
      await tester.sendKeyEvent(select);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    expect(ctx.services.accounts.all.value.where((account) => account.pin == '1111'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('several people are not asked when that is turned off', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')], isAskingWho: false);

    expect(ctx.services.accounts.active.value?.userName, 'Amy');
    expect(find.byType(HomeShell), findsOneWidget);
    await ctx.finish();
  });

  group('on a phone', () {
    /// Zed was the last one here.
    Future<TestContext> pickUp(WidgetTester tester, {String? pin, bool isAskingWho = false}) async {
      final ctx = TestContext(tester, MusicServer(songs: 3).all());
      final store = AccountStore(ctx.platform.store);
      for (final account in [_newAccount('u2', 'Amy'), _newAccount('u1', 'Zed')]) {
        await store.signIn(account, address: Uri.parse('http://server'));
      }
      await store.update(store.last!, (known) => known.copyWith(pin: () => pin, isPinAlwaysAsked: pin != null));
      DevicePreferences(ctx.platform.store, use: DeviceUse.carried).isAskingWho.value = isAskingWho;
      ctx.platform.whileHidden = WhileHidden.music;
      await ctx.start(isSignedIn: false, phone: const Size(390, 844));
      return ctx;
    }

    Future<void> putAway(TestContext ctx, Duration time) async {
      hideApp(ctx.tester);
      await ctx.tester.pump(time);
      showApp(ctx.tester);
      await ctx.settle();
    }

    testWidgets('nobody is asked anything, at the start or later', (tester) async {
      final ctx = await pickUp(tester);
      expect(find.byType(HomeShell), findsOneWidget);

      await putAway(ctx, const Duration(hours: 3));

      expect(find.byType(HomeShell), findsOneWidget);
      expect(ctx.services.accounts.active.value?.userName, 'Zed');
      await ctx.finish();
    });

    testWidgets('someone who wants their PIN asked for enters it, and nothing else', (tester) async {
      final ctx = await pickUp(tester, pin: '1234');
      expect(find.text('PIN for Zed'), findsOneWidget);
      expect(find.byType(HomeShell), findsNothing);

      await _tapPin(ctx);

      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(PeopleScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('whoever is the only one left, and never was here, is nobody until their PIN is entered', (
      tester,
    ) async {
      final ctx = TestContext(tester, MusicServer(songs: 3).all());
      final store = AccountStore(ctx.platform.store);
      final (amy, zed) = (_newAccount('u2', 'Amy', pin: '1234'), _newAccount('u1', 'Zed'));
      for (final account in [amy, zed]) {
        await store.signIn(account, address: Uri.parse('http://server'), proof: Proof.password);
      }
      await store.remove(zed);

      await ctx.start(isSignedIn: false, phone: const Size(390, 844));
      expect(find.text('PIN for Amy'), findsOneWidget);
      expect(ctx.running!.session.value, isNull);
      await _tapPin(ctx);

      expect(ctx.running!.session.value?.account.userName, 'Amy');
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('music goes on while the PIN is asked for, and is still there after it', (tester) async {
      final ctx = await pickUp(tester, pin: '1234');
      await _tapPin(ctx);
      await ctx.playSongs(3);
      final session = ctx.session;

      await putAway(ctx, lockedReturnLimit);
      expect(find.text('PIN for Zed'), findsOneWidget);
      expect(session.player.playback.state.value.phase, PlaybackPhase.playing);
      final playing = ctx.playing;
      await _tapPin(ctx);

      expect((ctx.session, ctx.playing), (session, playing));
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await ctx.finish();
    });

    for (final (pin, what) in [(null, 'set'), ('9999', 'changed')]) {
      testWidgets('a PIN that was $what meanwhile is the one that lets in, and the music goes on', (tester) async {
        final ctx = await pickUp(tester, pin: pin);
        if (pin != null) {
          await ctx.services.accounts.activate(ctx.services.accounts.active.value);
          await ctx.settle();
        }
        await ctx.playSongs(3);
        final session = ctx.session;
        await ctx.services.accounts.update(
          session.account,
          (known) => known.copyWith(userName: 'Zoe', pin: () => '1234', isPinAlwaysAsked: true),
        );

        await putAway(ctx, lockedReturnLimit);
        expect(find.text('PIN for Zoe'), findsOneWidget);
        await _tapPin(ctx);

        expect(find.byType(NowPlayingScreen), findsOneWidget);
        expect(ctx.session, session);
        expect(session.player.playback.state.value.phase, PlaybackPhase.playing);
        await ctx.finish();
      });
    }

    testWidgets('a video that another device asks for waits until the PIN is entered', (tester) async {
      final ctx = await pickUp(tester, pin: '1234');
      await _tapPin(ctx);
      await ctx.playSongs(3);
      final player = ctx.session.player;
      await putAway(ctx, lockedReturnLimit);
      expect(player.isMoving, isTrue);

      unawaited(player.play(BaseItemDto(newFilm(1))));
      await ctx.settle();
      expect(find.text('PIN for Zed'), findsOneWidget);
      expect(player.playback.state.value.phase, isNot(anyOf(PlaybackPhase.loading, PlaybackPhase.playing)));
      await _tapPin(ctx);

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(player.playback.state.value.phase, PlaybackPhase.playing);
      await ctx.finish();
    });

    testWidgets('a film that was on when the phone was put away stays paused behind the PIN', (tester) async {
      final ctx = await pickUp(tester, pin: '1234');
      await _tapPin(ctx);
      await ctx.play(newFilm(1));
      await ctx.settle();
      final player = ctx.session.player;

      await putAway(ctx, lockedReturnLimit);
      expect(find.text('PIN for Zed'), findsOneWidget);
      expect(player.isMoving, isFalse);
      await _tapPin(ctx);

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(player.playback.state.value.phase, PlaybackPhase.paused);
      await ctx.finish();
    });

    testWidgets('where everyone is always shown, somebody else can be chosen, and no page of the last one is seen', (
      tester,
    ) async {
      final ctx = await pickUp(tester, isAskingWho: true);
      expect(find.text("Who's watching?"), findsOneWidget);

      await tester.drag(find.text('Zed'), const Offset(250, 0));
      await tester.pump();
      await tester.tap(find.text('Amy'));
      for (var i = 0; i < 50 && find.byType(HomeShell).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(SessionScope.of(tester.element(find.byType(HomeShell))).account.userName, 'Amy');
      await ctx.finish();
    });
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

    await ctx.press([up, left, left, select]);
    await ctx.press([down, select]);

    expect(find.byType(ConnectScreen), findsOneWidget);
    expect(find.text('Home'), findsWidgets);
    await ctx.finish();
  });

  group('switching during a video', () {
    Future<TestContext> start(WidgetTester tester, {String? pin}) async {
      final ctx = await _start(tester, [
        _newAccount('u1', 'Zed'),
        _newAccount('u2', 'Amy', pin: pin),
      ], isAskingWho: false);
      await ctx.services.accounts.activate(ctx.services.accounts.find('s1/u1'));
      await ctx.settle();
      await ctx.play(newFilm(1));
      await tester.tap(find.text('More'));
      await ctx.settle();
      await ctx.choose('Switch person');
      return ctx;
    }

    testWidgets('closes it and starts at the first screen of the other person', (tester) async {
      final ctx = await start(tester);

      await ctx.choose('Amy');

      expect(ctx.services.accounts.active.value?.userName, 'Amy');
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      expect(ctx.platform.player.sessions.single.log, contains('close'));
      await ctx.finish();
    });

    testWidgets('pauses it for the PIN, and leads back to it without one', (tester) async {
      final ctx = await start(tester, pin: '1234');

      await ctx.choose('Amy');
      expect(find.byType(PinScreen), findsOneWidget);
      expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
      await ctx.back();

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(ctx.services.accounts.active.value?.userName, 'Zed');
      await ctx.finish();
    });

    testWidgets('tells the server where it stopped before someone is removed', (tester) async {
      final ctx = await start(tester);
      await ctx.choose('Manage people');

      await ctx.press([down, right, select, select]);
      expect(ctx.services.accounts.all.value.single.userName, 'Amy');

      final told = [for (final request in ctx.server.requests) request.uri.path];
      expect(told, contains('/Sessions/Playing/Stopped'));
      expect(told.indexOf('/Sessions/Playing/Stopped'), lessThan(told.indexOf('/Sessions/Logout')));
      await ctx.finish();
    });

    testWidgets('leads back to it from managing people', (tester) async {
      final ctx = await start(tester);

      await ctx.choose('Manage people');
      expect(find.byType(PeopleScreen), findsOneWidget);
      await ctx.press([select]);

      expect(find.byType(PeopleScreen), findsNothing);
      expect(find.byType(PlayerScreen), findsOneWidget);
      await ctx.finish();
    });
  });

  group('a channel that is still opening is given back before the sign-in ends', () {
    for (final (name, isThere) in [('of whoever is there', true), ('of someone who has left', false)]) {
      testWidgets(name, (tester) async {
        final (zed, amy) = (_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy'));
        final ctx = await _start(tester, [amy, zed], isAskingWho: false);
        final opening = Completer<Object?>();
        ctx.server.answers.addAll({'POST /Items/c1/PlaybackInfo': opening, 'POST /LiveStreams/Close': 204});
        await ctx.play(newChannel(1));

        if (isThere) {
          unawaited(ctx.session.signOut());
        } else {
          await ctx.services.accounts.activate(amy);
          await ctx.settle();
          unawaited(ctx.services.signOut(zed));
        }
        await ctx.settle();
        expect(ctx.services.accounts.all.value.single.userName, 'Amy');
        expect(ctx.server.to('/Sessions/Logout'), isEmpty);
        opening.complete({
          'MediaSources': [
            {'Id': 'live1', 'LiveStreamId': 'tuner1', 'TranscodingUrl': '/videos/c1/live.m3u8'},
          ],
        });
        await ctx.settle();

        const last = ['/LiveStreams/Close', '/Sessions/Logout'];
        final ends = ctx.server.requests.where((request) => last.contains(request.uri.path));
        expect([for (final request in ends) request.uri.path], last);
        expect([for (final request in ends) request.headers['Authorization']], everyElement(contains('token-u1')));
        await ctx.finish();
      });
    }
  });

  group('switching from a page', () {
    Future<TestContext> start(WidgetTester tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')], isAskingWho: false);
      openReadingPage(tester.element(find.byType(HomeShell)), title: 'Story', children: const [SizedBox(height: 90)]);
      await ctx.settle();
      return ctx;
    }

    testWidgets('is one press up from its top', (tester) async {
      final ctx = await start(tester);

      await ctx.press([up, select]);
      expect(find.text('Manage people'), findsOneWidget);
      await ctx.choose('Zed');

      expect(ctx.services.accounts.active.value?.userName, 'Zed');
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.byType(ReadingPage), findsNothing);
      await ctx.finish();
    });

    testWidgets('gives the remote back with down and with back', (tester) async {
      final ctx = await start(tester);

      await ctx.press([up, down, select]);
      expect(find.text('Manage people'), findsNothing);
      await ctx.press([up]);
      await ctx.back();
      expect(find.byType(ReadingPage), findsOneWidget);
      await ctx.back();

      expect(find.byType(ReadingPage), findsNothing);
      await ctx.finish();
    });

    testWidgets('is not offered while someone says who they are', (tester) async {
      final ctx = await start(tester);
      await ctx.press([up, select]);
      await ctx.choose('Add someone');

      expect(find.byType(ConnectScreen), findsOneWidget);
      expect(tester.widget<ScreenCorner>(find.byType(ScreenCorner).last).hasPerson, isFalse);
      await ctx.finish();
    });
  });

  group('managing people', () {
    testWidgets('leads back to where someone was', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')], isAskingWho: false);
      final session = ctx.session;
      await ctx.press([up, left, left, select]);
      await ctx.choose('Manage people');
      expect(find.byType(PeopleScreen), findsOneWidget);

      await ctx.back();

      expect(find.byType(PeopleScreen), findsNothing);
      expect(ctx.session, session);
      await ctx.finish();
    });

    testWidgets('goes on with whoever was watching when they are chosen', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')], isAskingWho: false);
      final session = ctx.session;
      await ctx.press([up, left, left, select]);
      await ctx.choose('Manage people');

      await ctx.press([select]);

      expect(find.byType(PeopleScreen), findsNothing);
      expect(ctx.session, session);
      await ctx.finish();
    });

    testWidgets('locks out whoever has a PIN, and asks before it closes the app', (tester) async {
      final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
      await ctx.press([select]);
      await ctx.type('1234');
      await ctx.press([up, left, left, select]);
      await ctx.choose('Manage people');
      expect(ctx.services.accounts.active.value, isNull);

      await ctx.back();

      expect(find.text('Close Everyfin?'), findsOneWidget);
      expect(ctx.platform.exits, 0);
      await ctx.finish();
    });
  });

  testWidgets('a PIN keeps a profile closed until it is right', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
    await ctx.press([select]);
    expect(find.byType(PinScreen), findsOneWidget);

    await ctx.type('1111');
    expect(find.text("That's not the right PIN"), findsOneWidget);
    expect(ctx.services.accounts.active.value, isNull);
    await ctx.type('1234');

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
      await ctx.press([down, down, select]);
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
      await ctx.type('1234');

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

  testWidgets('a digit of a PIN that is held down counts once', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed', pin: '1234')]);
    await ctx.press([select]);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.digit1, character: '1');
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.digit1, character: '1');
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.digit1, character: '1');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.digit1);
    await ctx.type('234');

    expect(find.byType(HomeShell), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a PIN is set by entering it twice, and removed by entering it once', (tester) async {
    final ctx = await _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy')]);

    await ctx.press([down, select]);
    await ctx.type('1234');
    await ctx.type('1234');
    expect(ctx.services.accounts.all.value.last.pin, '1234');

    await ctx.press([right, select]);
    await ctx.type('1234');

    expect(ctx.services.accounts.all.value.last.pin, isNull);
    // The highlight is on them again, and not on the button to remove them.
    await ctx.press([select]);
    expect(ctx.services.accounts.active.value?.userName, 'Amy');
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
    await ctx.type('1234');

    expect(ctx.services.accounts.all.value.single.userName, 'Zed');
    await ctx.finish();
  });

  group('at a desk', () {
    final more = find.byIcon(AppIcons.more);

    Future<TestContext> startAtDesk(WidgetTester tester, {String? pin}) =>
        _start(tester, [_newAccount('u1', 'Zed'), _newAccount('u2', 'Amy', pin: pin)], window: const Size(1280, 800));

    testWidgets('everyone has a button of their own, for whoever points at them', (tester) async {
      final ctx = await startAtDesk(tester);
      expect(find.byType(ButtonRow), findsNothing);
      final mouse = TestMouse(ctx);

      await mouse.pointAt(find.text('Zed'));
      expect(more, findsOneWidget);
      await ctx.shoot('desk_people');
      await mouse.pointAt(more);
      await ctx.shoot('desk_people_more');
      await mouse.press();

      expect(ctx.choices, ['Set a PIN', 'Remove from this computer']);
      await ctx.shoot('desk_people_menu');
      await mouse.click(find.text('Remove from this computer'));
      await mouse.click(find.text('Remove'));
      expect(ctx.services.accounts.all.value.single.userName, 'Amy');
      await ctx.finish();
    });

    testWidgets('the other button of the mouse opens the same, but not for adding someone', (tester) async {
      final ctx = await startAtDesk(tester);
      final mouse = TestMouse(ctx);

      await mouse.click(find.text('Add someone'), button: kSecondaryButton);
      expect(more, findsNothing);
      expect(find.text('Set a PIN'), findsNothing);
      await mouse.click(find.text('Zed'), button: kSecondaryButton);
      await mouse.click(find.text('Set a PIN'));

      expect(find.text('Choose a PIN for Zed'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a click on someone is still them', (tester) async {
      final ctx = await startAtDesk(tester);
      final mouse = TestMouse(ctx);

      await mouse.pointAt(find.text('Zed'));
      await mouse.pointAt(more);
      await mouse.click(find.text('Zed'));

      expect(ctx.services.accounts.active.value?.userName, 'Zed');
      await ctx.finish();
    });

    testWidgets('a click on someone is them, also where the keys had gone to their button', (tester) async {
      final ctx = await startAtDesk(tester);
      final mouse = TestMouse(ctx);
      await mouse.pointAt(find.text('Zed'));
      await ctx.press([down]);

      await mouse.press();

      expect(ctx.services.accounts.active.value?.userName, 'Zed');
      await ctx.finish();
    });

    testWidgets('the keys reach the button from the person, and leave it again', (tester) async {
      final ctx = await startAtDesk(tester, pin: '1234');

      await ctx.press([down, select]);
      expect(ctx.choices, ['Change PIN', 'Remove PIN', 'Remove from this computer']);
      await ctx.back();
      await ctx.press([up, select]);
      expect(find.text('PIN for Amy'), findsOneWidget);
      await ctx.back();

      await ctx.press([down, left, select]);
      expect(ctx.services.accounts.active.value?.userName, 'Zed');
      await ctx.finish();
    });

    testWidgets('the menu key opens it, and after a PIN was removed the keys are on the person', (tester) async {
      final ctx = await startAtDesk(tester, pin: '1234');

      await ctx.press([LogicalKeyboardKey.contextMenu, down, select]);
      await ctx.type('1234');
      expect(ctx.services.accounts.all.value.last.pin, isNull);
      await ctx.press([select]);

      expect(ctx.services.accounts.active.value?.userName, 'Amy');
      await ctx.finish();
    });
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
    ctx.server.answers.addAll({
      'GET /Users/Me': 401,
      'GET /System/Info/Public': {'Id': 's1'},
    });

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

  group('a long row of libraries', () {
    Future<TestContext> start(WidgetTester tester) async {
      final ctx = TestContext(tester, {
        'GET /UserViews': newPage([
          for (var i = 0; i < 14; i++)
            {'Id': 'v$i', 'Name': 'Library number $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
        ]),
      });
      await ctx.start();
      return ctx;
    }

    void expectInView(WidgetTester tester, Finder button) {
      final bar = tester.getRect(find.ancestor(of: button, matching: find.byType(ButtonRow)));
      final place = tester.getRect(button);
      expect(place.left, greaterThanOrEqualTo(bar.left));
      expect(place.right, lessThanOrEqualTo(bar.right));
    }

    Finder button(String label) =>
        find.descendant(of: find.byType(ButtonRow), matching: find.bySemanticsLabel(label)).first;

    testWidgets('follows the highlight', (tester) async {
      final ctx = await start(tester);

      await ctx.press([up, for (var i = 0; i < 14; i++) right]);

      await ctx.shoot('top_bar');
      expectInView(tester, find.text('Library number 13'));
      await ctx.finish();
    });

    testWidgets('shows what is open once someone goes on from the picture of the person', (tester) async {
      final ctx = await start(tester);
      await ctx.press([up, for (var i = 0; i < 14; i++) right]);
      await tester.sendKeyDownEvent(left);
      for (var i = 0; i < 20; i++) {
        await tester.sendKeyRepeatEvent(left);
      }
      await tester.sendKeyUpEvent(left);
      await ctx.settle();

      await ctx.press([down]);

      expect(tester.widget<LibraryView>(find.byType(LibraryView)).view.id, 'v13');
      expectInView(tester, find.descendant(of: find.byType(ButtonRow), matching: find.text('Library number 13')));
      await ctx.finish();
    });

    testWidgets('goes along when back leads to the home screen', (tester) async {
      final ctx = await start(tester);
      await ctx.press([up, for (var i = 0; i < 14; i++) right]);

      await ctx.back();
      await ctx.press([up]);

      final home = tester.widget<Container>(find.ancestor(of: find.text('Home'), matching: find.byType(Container)));
      expect((home.decoration! as BoxDecoration).color, Palette.focus);
      expectInView(tester, find.text('Home'));
      await ctx.finish();
    });

    testWidgets('shows what a phone has opened', (tester) async {
      final ctx = await start(tester);
      await ctx.press([up, for (var i = 0; i < 14; i++) right]);

      ctx.session.places.add(Place.search);
      await ctx.settle();
      expectInView(tester, button('Search'));

      ctx.session.places.add(Place.settings);
      await ctx.settle();
      expectInView(tester, button('Settings'));
      await ctx.finish();
    });

    testWidgets('always leaves the way to other people in view', (tester) async {
      final ctx = await start(tester);
      final avatar = find.descendant(of: find.byType(ButtonRow), matching: find.byType(Avatar));
      final place = tester.getRect(avatar);

      await ctx.press([up, for (var i = 0; i < 14; i++) right]);

      expect(tester.getRect(avatar), place);
      await ctx.press([for (var i = 0; i < 16; i++) left, select]);
      expect(find.text('Manage people'), findsOneWidget);
      await ctx.finish();
    });
  });
}
