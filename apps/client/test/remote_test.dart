import 'package:client/components/toasts.dart';
import 'package:client/constants.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/live_tv/channel_screen.dart';
import 'package:client/screens/live_tv/guide_view.dart';
import 'package:client/screens/live_tv/programme_screen.dart';
import 'package:client/screens/player_controls.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';

const _administrator = {
  'GET /Users/Me': {
    'Id': 'u1',
    'Name': 'Zed',
    'Policy': {'IsAdministrator': true},
  },
};

void main() {
  Future<TestContext> newContext(WidgetTester tester, [Map<String, Object?> answers = const {}]) async {
    final ctx = TestContext(tester, answers);
    await ctx.start();
    return ctx;
  }

  Future<void> obey(TestContext ctx, String name, [Map<String, String> arguments = const {}]) async {
    ctx.socket.emit(SessionMessageType.generalCommand, {'Name': name, 'Arguments': arguments});
    await ctx.settle();
  }

  Future<void> playNow(TestContext ctx) async {
    ctx.server.answers['GET /Items'] = newPage([newFilm(3)]);
    ctx.socket.emit(SessionMessageType.play, {
      'ItemIds': ['m3'],
      'PlayCommand': 'PlayNow',
    });
    await ctx.settle();
  }

  group('controlled from a phone', () {
    testWidgets('announces itself, and plays what is sent', (tester) async {
      final ctx = await newContext(tester);

      await playNow(ctx);

      expect(ctx.server.to('/Sessions/Capabilities/Full'), hasLength(1));
      expect(find.text('Film 3'), findsOneWidget);
      expect(ctx.platform.player.sessions.single.log, contains('play'));
      await ctx.finish();
    });

    testWidgets('moves, selects and goes back as if with the remote', (tester) async {
      final ctx = await newContext(tester);

      await obey(ctx, 'MoveDown');
      await obey(ctx, 'MoveRight');
      await obey(ctx, 'Select');
      expect(find.text('More like this'), findsOneWidget);

      await obey(ctx, 'Back');

      expect(find.text('More like this'), findsNothing);
      await ctx.finish();
    });

    testWidgets('takes the screensaver away with the first press, and does no more with it', (tester) async {
      final ctx = await newContext(tester);
      ctx.services.idle.rest();
      await ctx.settle();

      await obey(ctx, 'Select');
      expect(ctx.services.idle.isIdle.value, isFalse);
      expect(find.text('More like this'), findsNothing);

      await obey(ctx, 'Select');
      expect(find.text('More like this'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes to search and types there, replacing what stood there', (tester) async {
      final ctx = await newContext(tester);

      await obey(ctx, 'GoToSearch');
      await obey(ctx, 'SendString', {'String': 'old words'});
      await obey(ctx, 'SendString', {'String': 'Déjà vu 2'});

      expect(find.text('Déjà vu 2'), findsOneWidget);
      expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
      await ctx.finish();
    });

    testWidgets('goes home and to the settings from anywhere', (tester) async {
      final ctx = await newContext(tester);
      await ctx.press([down, select]);

      await obey(ctx, 'GoToSettings');
      expect(find.text('Password, other devices and signing out'), findsOneWidget);

      await obey(ctx, 'GoHome');
      expect(find.text('Continue watching'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('opens the guide once, over home', (tester) async {
      final server = LiveTvServer(tester);
      final ctx = server.context;
      await ctx.start();

      await obey(ctx, 'Guide');
      await obey(ctx, 'Guide');
      expect(find.byType(GuideView), findsOneWidget);

      await ctx.back();
      expect(find.byType(GuideView), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has no guide without live TV', (tester) async {
      final ctx = await newContext(tester);

      await obey(ctx, 'Guide');

      expect(find.byType(GuideView), findsNothing);
      await ctx.finish();
    });

    testWidgets('shows what is browsed there, one page at a time', (tester) async {
      final ctx = await newContext(tester);

      await obey(ctx, 'DisplayContent', {'ItemId': 'm3'});
      await obey(ctx, 'DisplayContent', {'ItemId': 'm4'});
      expect(find.text('Film 4'), findsOneWidget);

      await ctx.back();

      expect(find.text('Continue watching'), findsOneWidget);
      await ctx.finish();
    });

    for (final (what, itemOf, screen) in <(String, Map<String, Object?> Function(LiveTvServer server), Type)>[
      ('a channel', (_) => newChannel(2), ChannelScreen),
      ('what is on now', (server) => server.newShow(2, 0), ProgrammeScreen),
      ('a recording in the making', newRecording, DetailsScreen),
      ('a song without an album', (_) => {'Id': 'lone', 'Name': 'Alone', 'Type': 'Audio'}, DetailsScreen),
    ]) {
      testWidgets('shows the page of $what without playing it, and keeps the first screen', (tester) async {
        final server = LiveTvServer(tester);
        final item = itemOf(server);
        final ctx = server.context;
        ctx.server.answers['GET /Items/${item['Id']}'] = item;
        await ctx.start();

        await obey(ctx, 'DisplayContent', {'ItemId': '${item['Id']}'});
        expect(find.byType(screen), findsOneWidget);
        expect(ctx.session.player.isIdle, isTrue);

        await obey(ctx, 'DisplayContent', {'ItemId': 'm4'});
        expect(find.text('Film 4'), findsOneWidget);
        await ctx.back();

        expect(find.byType(DetailsScreen), findsNothing);
        expect(find.byType(HomeShell), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('shows a message for as long as asked, or until it is read', (tester) async {
      final ctx = await newContext(tester);

      await obey(ctx, 'DisplayMessage', {'Header': 'Kitchen', 'Text': 'Dinner soon', 'TimeoutMs': '3000'});
      expect(find.text('Dinner soon'), findsOneWidget);
      await ctx.settle(const Duration(seconds: 3));
      expect(find.text('Dinner soon'), findsNothing);

      await obey(ctx, 'DisplayMessage', {'Text': 'Dinner is ready'});
      await obey(ctx, 'DisplayMessage', {'Header': 'Kitchen', 'Text': 'It gets cold'});
      expect(find.text('Dinner is ready'), findsOneWidget);
      expect(find.text('It gets cold'), findsNothing);

      await ctx.press([select]);
      expect(find.text('It gets cold'), findsOneWidget);

      await ctx.press([select]);
      expect(find.text('It gets cold'), findsNothing);
      await ctx.finish();
    });

    testWidgets('stays on screen when what is behind it goes away, until it is read', (tester) async {
      final ctx = await newContext(tester);
      await playNow(ctx);
      await obey(ctx, 'DisplayMessage', {'Text': 'Dinner is ready'});

      await ctx.session.player.stop();
      await ctx.settle();
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.text('Dinner is ready'), findsOneWidget);

      await ctx.back();
      expect(find.text('Dinner is ready'), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('does not cover a message nobody has read with a page', (tester) async {
      final ctx = await newContext(tester);
      await obey(ctx, 'DisplayMessage', {'Text': 'Dinner is ready'});

      await obey(ctx, 'DisplayContent', {'ItemId': 'm3'});
      expect(find.text('Dinner is ready'), findsOneWidget);
      await ctx.press([select]);
      expect(find.byType(DetailsScreen), findsNothing);

      await obey(ctx, 'DisplayContent', {'ItemId': 'm3'});
      expect(find.byType(DetailsScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('keeps the controls up while someone moves along them', (tester) async {
      final ctx = await newContext(tester);
      await playNow(ctx);
      await obey(ctx, 'MoveDown');

      for (final move in ['MoveRight', 'MoveLeft']) {
        await ctx.settle(controlsTimeout ~/ 2);
        expect(find.byType(PlayerControls), findsOneWidget);
        await obey(ctx, move);
      }

      await ctx.settle(controlsTimeout);
      expect(find.byType(PlayerControls), findsNothing);
      await ctx.finish();
    });

    testWidgets('changes the sound of a video, and says so', (tester) async {
      final ctx = await newContext(tester);
      await playNow(ctx);

      await obey(ctx, 'SetVolume', {'Volume': '40'});
      expect(find.text('Volume 40%'), findsOneWidget);
      expect(ctx.platform.player.sessions.single.log.last, 'volume 0.40');

      await obey(ctx, 'Mute');
      expect(find.text('Volume 40%'), findsNothing);
      expect(find.text('Sound is off'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('explains what cannot be done', (tester) async {
      final ctx = await newContext(tester, {'GET /Items/m3/LocalTrailers': const <Object>[]});

      await obey(ctx, 'PlayTrailers', {'ItemId': 'm3'});

      expect(find.text('There is no trailer for this on your server'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('a server that has something to say', () {
    testWidgets('restarts and comes back, after which lists are loaded again', (tester) async {
      final ctx = await newContext(tester);

      ctx.socket.emit(SessionMessageType.serverRestarting);
      await ctx.settle();
      expect(find.text('Your server is restarting'), findsOneWidget);
      final before = ctx.server.to('/UserItems/Resume').length;

      ctx.socket.hangUp();
      await ctx.settle(reconnectDelays.first + const Duration(seconds: 1));
      expect(find.text('Your server is back'), findsOneWidget);

      await ctx.settle(const Duration(seconds: 3));
      expect(ctx.server.to('/UserItems/Resume').length, before + 1);
      await ctx.finish();
    });

    testWidgets('tells an administrator about plugins', (tester) async {
      final ctx = await newContext(tester, _administrator);

      ctx.socket.emit(SessionMessageType.packageInstallationCompleted, {'Name': 'Trailers'});
      await ctx.settle();

      expect(find.text('Trailers is installed'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('signs out someone who was removed, and says why', (tester) async {
      final ctx = await newContext(tester);

      ctx.server.answers.addAll({
        'GET /Users/Me': 401,
        'GET /System/Info/Public': {'Id': 's1'},
      });
      ctx.socket.emit(SessionMessageType.userDeleted, 'u1');
      await ctx.settle();

      expect(ctx.services.accounts.all.value.single.isSignedOut, isTrue);
      expect(find.text('Your server signed Zed out'), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('at most three messages stand in the corner', (tester) async {
    final toasts = Toasts(isQuiet: () => false);
    for (var i = 0; i < 5; i++) {
      toasts.show(Toast('$i'));
    }

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ToastHost(toasts: toasts, child: const SizedBox.expand()),
      ),
    );

    expect(find.text('1'), findsNothing);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
