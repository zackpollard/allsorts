import 'dart:async';

import 'package:client/app.dart';
import 'package:client/components/button_row.dart';
import 'package:client/components/button_tiles.dart';
import 'package:client/components/desk_field.dart';
import 'package:client/components/face.dart';
import 'package:client/components/digit_pad.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/pressable.dart';
import 'package:client/icons.dart';
import 'package:client/input/remote.dart';
import 'package:client/screens/form_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/music/music_list_view.dart';
import 'package:client/screens/pin_screen.dart';
import 'package:client/screens/player/cover.dart';
import 'package:client/screens/remote/remote_pad.dart';
import 'package:client/screens/settings/approve_device_screen.dart';
import 'package:client/screens/sign_in_by_hand.dart';
import 'package:client/screens/sign_in_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'music_server.dart';

/// The smallest that the window gets and one that people have beside other windows, as they open and at the largest
/// zoom level each has room for.
const _looks = [(Size(640, 360), 100), (Size(640, 360), 110), (Size(853, 480), 100), (Size(853, 480), 150)];

/// Pages with everything on them that can be there. That nothing runs over an edge is part of every test.
void main() {
  BuildContext home(WidgetTester tester) => tester.element(find.byType(HomeShell));

  /// Everything [what] finds can be clicked, and every word on [page] can be read.
  void expectWhole(WidgetTester tester, Finder page, Finder what) {
    final window = Offset.zero & tester.view.physicalSize;
    final parts = find.descendant(of: page, matching: what);
    final count = parts.evaluate().length;
    expect(count, isPositive);
    expect(parts.hitTestable(), findsNWidgets(count));
    for (var i = 0; i < count; i++) {
      final place = tester.getRect(parts.at(i));
      expect(window.expandToInclude(place), window, reason: '${parts.at(i)} is cut');
    }
    final words = find.descendant(of: page, matching: find.byType(RichText));
    for (var i = 0; i < words.evaluate().length; i++) {
      expect(tester.getRect(words.at(i)).height, greaterThan(9), reason: 'Smaller than this, nobody can read it');
    }
  }

  void check(
    String name,
    Future<TestContext> Function(WidgetTester tester, Size window) start,
    Future<void> Function(TestContext ctx) open, {
    required Finder page,
    required Finder what,
  }) {
    for (final (window, zoom) in _looks) {
      testWidgets('$name is whole at ${window.width.round()} × ${window.height.round()} and $zoom %', (tester) async {
        final ctx = await start(tester, window);
        ctx.services.zoomOf(ctx.running!.session.value).value = zoom;
        await ctx.settle();

        await open(ctx);

        await ctx.shoot('${name.replaceAll(' ', '_')}-${window.width.round()}-$zoom');
        expectWhole(tester, page, what);
        await ctx.finish();
      });
    }
  }

  Future<TestContext> atHome(WidgetTester tester, Size window) async {
    final ctx = TestContext(tester, {
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Zed',
        'Policy': {'IsAdministrator': true, 'EnableMediaPlayback': true},
      },
      'POST /QuickConnect/Authorize': 404,
    });
    await ctx.start(window: window);
    return ctx;
  }

  group('a page', () {
    check(
      'for a PIN',
      atHome,
      (ctx) async {
        unawaited(enterPin(home(ctx.tester), title: 'PIN for Zed', accepts: (_) => false));
        await ctx.settle();
        await ctx.type('1234');
      },
      page: find.byType(PinScreen),
      what: find.byType(Pressable),
    );

    check(
      'for signing in another device',
      atHome,
      (ctx) async {
        unawaited(Navigator.of(home(ctx.tester)).push(screenRoute<void>(const ApproveDeviceScreen())));
        await ctx.settle();
        await ctx.type('123456');
        expect(find.byType(DigitPad), findsOneWidget);
        expect(find.text('For Zed'), findsOneWidget);
      },
      page: find.byType(ApproveDeviceScreen),
      what: find.byType(Pressable),
    );

    check(
      'with three lines to fill in',
      atHome,
      (ctx) async {
        final lines = [for (final label in 'Old New Again'.split(' ')) FormLine(label: label, isSecret: true)];
        unawaited(
          fillIn(
            home(ctx.tester),
            title: 'Change password',
            lines: lines,
            check: (_) async => const FormProblem('Those two were not the same', line: 2),
          ),
        );
        await ctx.settle();
        await ctx.press([enterKey, enterKey, enterKey]);
        expect(find.text('Those two were not the same'), findsOneWidget);
      },
      page: find.byType(AutofillGroup),
      what: find.byWidgetPredicate((widget) => widget is DeskField || widget is ButtonRow),
    );

    check(
      'with the songs of an artist',
      (tester, window) async {
        final ctx = TestContext(tester, MusicServer().all());
        await ctx.start(window: window);
        return ctx;
      },
      (ctx) async {
        final artist = BaseItemDto(const {'Id': 'ar1', 'Name': 'Ada', 'Type': 'MusicArtist'});
        const query = MusicQuery(MusicKind.songs, artistId: 'ar1');
        final page = screenRoute<void>(MusicListScreen(query: query, title: 'Ada', whole: artist));
        unawaited(Navigator.of(home(ctx.tester)).push(page));
        await ctx.settle();
      },
      page: find.byType(MusicListScreen),
      what: find.descendant(of: find.byType(ButtonRow), matching: find.byType(Pressable)),
    );
  });

  check(
    'the panel with the arrows of another device',
    atHome,
    (ctx) async {
      final session = SessionInfoDto(const {'Id': 's2', 'DeviceName': 'Television in the living room'});
      final device = RemotePlayer(
        link: ServerLink(
          client: ctx.session.client,
          events: ctx.session.events,
          news: SessionNews(events: ctx.session.events),
          userId: ctx.session.account.userId,
          session: session,
          isSeen: Observable(true),
          steady: () => Duration.zero,
          logger: ctx.logger,
        ),
        library: ctx.session.library,
        session: session,
        steady: () => Duration.zero,
        logger: ctx.logger,
        onStarted: () {},
        onProblem: (_) {},
      );
      unawaited(openRemotePad(home(ctx.tester), device));
      await ctx.settle();
    },
    page: find.ancestor(of: find.byIcon(AppIcons.arrowDown), matching: find.byType(RemoteArea)).first,
    what: find.byType(Pressable),
  );

  check(
    'why a channel does not play',
    (tester, window) async {
      final server = LiveTvServer(tester, answers: const {'POST /Items/c1/PlaybackInfo': 500});
      server.context.platform.relay = FakeRelay();
      return server.open(window: window);
    },
    (ctx) async {
      await ctx.press([select]);
      await ctx.settle(const Duration(seconds: 20));
      final panel = find.byType(ErrorPanel);
      final channel = ctx.tester.getRect(find.text('1   Channel 1'));
      expect(
        ctx.tester.getRect(find.descendant(of: panel, matching: find.byType(ButtonRow))).overlaps(channel),
        isFalse,
      );
    },
    page: find.byType(ErrorPanel),
    what: find.byType(Pressable),
  );

  for (final isAsking in [false, true]) {
    check(
      isAsking ? 'the question whether someone is still there' : 'what comes next',
      atHome,
      (ctx) async {
        final player = ctx.session.player;
        ctx.session.preferences.stillWatching.value = isAsking ? StillWatchingLimit.short : StillWatchingLimit.never;
        const name = 'The one in which everybody finds out about the boat, and about all of the others';
        Map<String, Object?> newEpisode(int number) =>
            newFilm(number, extra: {'Type': 'Episode', 'Name': name, 'ParentIndexNumber': 1, 'IndexNumber': number});
        ctx.server.answers['GET /Items/m1'] = newEpisode(1);
        unawaited(player.playAll([for (var i = 1; i <= 2; i++) BaseItemDto(newEpisode(i))], start: 0));
        await ctx.settle();
        final session = ctx.platform.player.sessions.single;
        const step = Duration(seconds: 4);
        for (var i = 0; isAsking && i < StillWatchingLimit.short.duration.inSeconds ~/ step.inSeconds; i++) {
          session.position = step * (i % 2);
          await ctx.tester.pump(step);
        }
        session.position = const Duration(minutes: 89, seconds: 59);
        await ctx.settle(const Duration(seconds: 3));
        session.sink.add(const PlayerEnded());
        await ctx.settle();
        expect(find.text('Are you still watching?'), isAsking ? findsOneWidget : findsNothing);
      },
      page: find.byType(UpNext),
      what: find.byType(Pressable),
    );
  }

  for (final window in {for (final (window, _) in _looks) window}) {
    testWidgets('signing in is whole at $window', (tester) async {
      final ctx = TestContext(tester, {
        'GET /System/Info/Public': {
          'Id': 's1',
          'ServerName': 'Home',
          'Version': '12.4.0',
          'StartupWizardCompleted': true,
        },
        'GET /Branding/Configuration': {'LoginDisclaimer': 'Down on Sunday.'},
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Initiate': {'Code': '482913', 'Secret': 'x'},
        'GET /QuickConnect/Connect': {'Authenticated': false},
        'GET /Users/Public': [
          for (final name in ['Zed', 'Amy']) {'Id': name, 'Name': name},
        ],
      });
      ctx.platform.otherApps = FakeApps();
      await ctx.start(isSignedIn: false, window: window);
      await ctx.press([select]);
      await ctx.enter('films');

      await ctx.shoot('sign_in-${window.width.round()}');
      if (find.byType(SignInByHand).evaluate().isNotEmpty) {
        // The smallest has the pages of a phone, where the code is behind a button.
        expectWhole(tester, find.byType(SignInByHand), find.byType(Face));
        await ctx.press([down, select]);
        await ctx.shoot('sign_in_form-${window.width.round()}');
        expectWhole(tester, find.bySubtype<AutofillGroup>(), find.byType(DeskField));
        expect(find.widgetWithText(BroadButton, 'Sign in').hitTestable(), findsOneWidget);
        return ctx.finish();
      }

      final code = tester.widget<RichText>(find.descendant(of: find.text('482 913'), matching: find.byType(RichText)));
      expect(
        tester.getSize(find.text('482 913')).height,
        lessThan(1.5 * code.textScaler.scale(code.text.style!.fontSize!)),
      );
      expectWhole(tester, find.byType(SignInScreen), find.byType(ButtonRow));
      expect(find.text('Zed').hitTestable(), findsOneWidget);
      await ctx.finish();
    });
  }
}
