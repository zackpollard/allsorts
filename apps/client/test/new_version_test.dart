import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/constants.dart';
import 'package:client/platform/shared/apple_clock.dart';
import 'package:client/platform/shared/linux_clock.dart';
import 'package:client/platform/shared/posix_clock.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/core/test/fake_releases.dart';
import 'harness.dart';
import 'music_server.dart';

const _offer = 'Everyfin 0.2.0 is there';
const _news = 'Films start sooner, and the guide remembers where you were.';

void main() {
  late FakeInstaller installer;

  /// An app that has just been opened, with 0.2.0 out.
  Future<TestContext> open(WidgetTester tester, {VersionWay? way, Size? window}) async {
    installer = FakeInstaller();
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [newFilm(1)],
    });
    ctx
      ..releases = FakeReleases(newRelease('0.2.0', news: _news))
      ..platform.versionWay = way ?? VersionInstalled(installer)
      ..platform.otherApps = FakeApps();
    await ctx.start(window: window);
    return ctx;
  }

  /// Nobody touches anything for as long as it takes to be asked something.
  Future<void> rest(TestContext ctx) => ctx.settle(const Duration(seconds: 20));

  /// The system has had the last word, which otherwise ends the app.
  Future<void> finishInstalled(TestContext ctx) async {
    expect(find.text('Installing Everyfin 0.2.0'), findsOneWidget);
    installer.answer.complete(InstallProblem.declined);
    await ctx.settle();
    await ctx.finish();
  }

  /// The file does not arrive before what this returns is completed.
  Completer<void> holdFile(TestContext ctx) {
    final end = Completer<void>();
    ctx.releases!.bytes = () async* {
      await end.future;
      yield List.filled(200, 1);
    };
    return end;
  }

  Future<TestContext> openOffered(WidgetTester tester, {VersionWay? way, Size? window}) async {
    final ctx = await open(tester, way: way, window: window);
    await rest(ctx);
    expect(find.text(_offer), findsOneWidget);
    return ctx;
  }

  group('a new version is offered', () {
    testWidgets('once the first page has been there for a while', (tester) async {
      final ctx = await open(tester);
      await ctx.settle(const Duration(seconds: 10));
      expect(ctx.releases!.questions, 0);
      expect(ctx.platform.store.values, isNot(contains('new_version')));

      await ctx.settle(const Duration(seconds: 10));
      await ctx.shoot('new_version_offer');
      expect(ctx.releases!.questions, 1);
      expect(find.text(_offer), findsOneWidget);
      expect(find.textContaining(_news), findsOneWidget);
      expect(ctx.isHighlighted('Install'), isTrue);
      await ctx.finish();
    });

    for (final (what, leave) in <(String, Future<void> Function(TestContext))>[
      ('a film plays', (ctx) => ctx.play(newFilm(1, extra: {'MediaType': 'Video'}))),
      (
        'music goes on beneath the first page',
        (ctx) async {
          await ctx.play(newSong(1));
          await ctx.back();
          expect(ctx.session.player.isIdle, isFalse);
          expect(ModalRoute.of(ctx.tester.element(find.byType(HomeShell)))!.isCurrent, isTrue);
        },
      ),
      ('somebody is in the settings', (ctx) => ctx.openSettings('Profile')),
      ('another part of the first page is open', (ctx) => ctx.press([up, right, right, right, right, right, right])),
      ('nobody is there', (ctx) async => ctx.services.idle.rest()),
    ]) {
      testWidgets('not while $what', (tester) async {
        final ctx = await open(tester);

        await leave(ctx);
        await rest(ctx);

        expect(ctx.releases!.questions, 0);
        expect(find.text(_offer), findsNothing);
        await ctx.finish();
      });
    }

    for (final (what, keepBusy) in <(String, Future<void> Function(TestContext))>[
      (
        'presses something all the time',
        (ctx) async {
          for (var i = 0; i < 20; i++) {
            await ctx.press([up, down]);
          }
        },
      ),
      (
        'holds a key',
        (ctx) async {
          await ctx.tester.sendKeyDownEvent(right);
          for (var i = 0; i < 20; i++) {
            await ctx.tester.sendKeyRepeatEvent(right);
            await ctx.settle();
          }
          await ctx.tester.sendKeyUpEvent(right);
        },
      ),
      (
        'moves a finger over it',
        (ctx) async {
          final finger = await ctx.tester.startGesture(const Offset(400, 400));
          for (var i = 0; i < 20; i++) {
            await finger.moveBy(const Offset(0, -2));
            await ctx.settle();
          }
          await finger.up();
        },
      ),
    ]) {
      testWidgets('not while somebody $what', (tester) async {
        final ctx = await open(tester);

        await keepBusy(ctx);

        expect(ctx.releases!.questions, 0);
        expect(find.text(_offer), findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('not while nobody can see the app, nor as soon as somebody can again', (tester) async {
      final ctx = await open(tester);
      hideApp(tester);
      await ctx.settle(const Duration(seconds: 28));
      expect(ctx.releases!.questions, 0);

      showApp(tester);
      await ctx.settle(const Duration(seconds: 3));
      expect(ctx.releases!.questions, 0);

      await rest(ctx);
      expect(ctx.releases!.questions, 1);
      expect(find.text(_offer), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('not when the app has gone out of sight while the answer took its time', (tester) async {
      final ctx = await open(tester);
      ctx.releases!.held = Completer();
      await rest(ctx);

      hideApp(tester);
      ctx.releases!.held!.complete();
      await rest(ctx);
      showApp(tester);
      await ctx.settle(const Duration(seconds: 3));
      expect(find.text(_offer), findsNothing);

      await rest(ctx);
      expect(find.text(_offer), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('not over what somebody has opened while the answer took its time', (tester) async {
      final ctx = await open(tester);
      ctx.releases!.held = Completer();
      await rest(ctx);
      expect(ctx.releases!.questions, 1);

      await ctx.openSettings('Profile');
      ctx.releases!.held!.complete();
      await rest(ctx);
      expect(find.text(_offer), findsNothing);

      await ctx.back();
      await ctx.back();
      await ctx.back();
      await rest(ctx);
      expect(find.text(_offer), findsOneWidget);
      expect(ctx.releases!.questions, 1);
      await ctx.finish();
    });

    testWidgets('once, for whoever wants it later', (tester) async {
      final ctx = await openOffered(tester);

      await ctx.press([right, select]);
      expect(find.text(_offer), findsNothing);
      await rest(ctx);
      expect(find.text(_offer), findsNothing);
      expect(installer.log, isEmpty);
      await ctx.finish();
    });

    testWidgets('on a computer, with the page to fetch it from', (tester) async {
      final ctx = await openOffered(tester, way: const VersionOnPage(), window: const Size(1280, 800));
      await ctx.shoot('new_version_page');

      await ctx.press([select]);
      expect(ctx.platform.otherApps!.opened, [Uri.parse('https://github.com/zackpollard/everyfin/releases/latest')]);
      expect(find.text(_offer), findsNothing);
      await ctx.finish();
    });

    testWidgets('on a computer without a browser with the address of that page', (tester) async {
      final ctx = await openOffered(tester, way: const VersionOnPage(), window: const Size(1280, 800));
      ctx.platform.otherApps!.canOpen = false;

      await ctx.press([select]);
      expect(find.text('https://github.com/zackpollard/everyfin/releases/latest'), findsOneWidget);
      await ctx.press([select]);
      expect(find.text(_offer), findsNothing);
      await ctx.finish();
    });

    testWidgets('nowhere but in the settings where nobody can install it', (tester) async {
      final ctx = await open(tester, way: const VersionTold());
      await rest(ctx);
      expect(find.text(_offer), findsNothing);

      await ctx.press([up, for (var i = 0; i < 12; i++) right, down, for (var i = 0; i < 12; i++) down]);
      await ctx.shoot('new_version_told');
      expect(find.text('Version $appVersion, on Test TV. 0.2.0 is out'), findsOneWidget);
      await ctx.press([select]);
      await ctx.shoot('new_version_told_about');
      expect(find.textContaining('0.2.0 is out. Looked on'), findsOneWidget);
      expect(find.text(_offer), findsNothing);
      await ctx.finish();
    });
  });

  group('a new version is installed', () {
    testWidgets('after one word, and with everything said that happens', (tester) async {
      final ctx = await openOffered(tester);
      final rest = Completer<void>();
      ctx.releases!.bytes = () async* {
        yield List.filled(84, 1);
        await rest.future;
        yield List.filled(116, 1);
      };

      await ctx.press([select]);
      await ctx.shoot('new_version_loading');
      expect(find.text('Fetching Everyfin 0.2.0'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      expect(ctx.isHighlighted('Carry on meanwhile'), isTrue);

      rest.complete();
      await ctx.settle();
      await ctx.shoot('new_version_installing');
      expect(installer.log, ['keep 200', 'install']);
      await finishInstalled(ctx);
    });

    testWidgets('only when asked again by somebody who went on meanwhile', (tester) async {
      final ctx = await openOffered(tester);
      final end = holdFile(ctx);
      await ctx.press([select, select]);
      expect(find.text('Fetching Everyfin 0.2.0'), findsNothing);

      await ctx.openSettings('Profile');
      end.complete();
      await rest(ctx);
      expect(installer.log, ['keep 200']);

      await ctx.back();
      await ctx.back();
      await ctx.back();
      await rest(ctx);
      await ctx.shoot('new_version_ready');
      expect(find.text('Everyfin 0.2.0 is ready'), findsOneWidget);
      await ctx.press([select]);
      expect(installer.log, ['keep 200', 'install']);
      await finishInstalled(ctx);
    });

    for (final (what, item) in [
      ('a film', newFilm(1, extra: {'MediaType': 'Video'})),
      ('music', newSong(1)),
    ]) {
      testWidgets('only when asked again after $what that began meanwhile', (tester) async {
        final ctx = await openOffered(tester);
        final end = holdFile(ctx);
        await ctx.press([select]);

        await ctx.play(item);
        end.complete();
        await ctx.settle();
        expect(ctx.session.player.isIdle, isFalse);
        expect(installer.log, ['keep 200']);

        unawaited(ctx.session.player.stop());
        await ctx.settle();
        expect(find.text('Everyfin 0.2.0 is ready'), findsOneWidget);
        await ctx.press([select]);
        expect(installer.log, ['keep 200', 'install']);
        await finishInstalled(ctx);
      });
    }

    testWidgets('once somebody has allowed it, and comes back', (tester) async {
      final ctx = await openOffered(tester);
      installer.isOwnerWilling = false;

      await ctx.press([select]);
      await ctx.shoot('new_version_permit');
      expect(find.text('Everyfin may not install anything yet'), findsOneWidget);
      await ctx.press([select]);
      expect(installer.log, ['ask']);

      hideApp(tester);
      showApp(tester);
      await ctx.settle();
      expect(find.text('Everyfin may not install anything yet'), findsOneWidget);

      hideApp(tester);
      installer.isOwnerWilling = true;
      showApp(tester);
      await ctx.settle();
      await finishInstalled(ctx);
    });

    testWidgets('with a word about the other apps, where all of them are allowed to at once', (tester) async {
      final ctx = await openOffered(tester);
      installer
        ..isOwnerWilling = false
        ..place = PermitPlace.everyApp;

      await ctx.press([select]);
      await ctx.shoot('new_version_permit_every_app');
      expect(find.textContaining('This allows it for every app, so turn it off again'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('also where the settings lie beside the app, as on a TV', (tester) async {
      final ctx = await openOffered(tester);
      installer.isOwnerWilling = false;
      await ctx.press([select, select]);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      installer.isOwnerWilling = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await ctx.settle();
      await finishInstalled(ctx);
    });

    testWidgets('only when asked again, after somebody else came while nobody had allowed it', (tester) async {
      final ctx = await openOffered(tester);
      installer.isOwnerWilling = false;
      await ctx.press([select]);
      expect(find.text('Everyfin may not install anything yet'), findsOneWidget);

      final accounts = ctx.services.accounts;
      final account = accounts.active.value;
      await accounts.activate(null);
      await ctx.settle();
      await accounts.activate(account);
      await ctx.settle();
      expect(find.text('Everyfin may not install anything yet'), findsNothing);

      await rest(ctx);
      expect(find.text(_offer), findsOneWidget);
      expect(find.textContaining("Last time it didn't get finished"), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('soon after somebody opens the app again, which the system has ended for allowing it', (tester) async {
      final ctx = await open(tester);
      ctx.platform.store.values['new_version'] = jsonEncode({
        'askedAt': testNow(tester).toUtc().toIso8601String(),
        'newest': ctx.releases!.newest!.toJson(),
        'wish': {'permitAskedAt': testNow(tester).toUtc().toIso8601String()},
      });
      final end = holdFile(ctx);

      await ctx.settle(const Duration(seconds: 5));
      expect(find.text('Fetching Everyfin 0.2.0'), findsOneWidget);
      end.complete();
      await ctx.settle();
      await finishInstalled(ctx);
    });

    for (final (problem, words, answer) in [
      (InstallProblem.otherKey, 'signed by someone else', 'OK'),
      (InstallProblem.noRoom, "isn't enough room", 'Try again'),
      (InstallProblem.declined, 'Nobody said yes', 'Try again'),
    ]) {
      testWidgets('or it is said why not: ${problem.name}', (tester) async {
        final ctx = await openOffered(tester);
        await ctx.press([select]);
        installer.answer.complete(problem);
        await ctx.settle();
        await ctx.shoot('new_version_${problem.name}');

        expect(find.text("Everyfin 0.2.0 isn't installed"), findsOneWidget);
        expect(find.textContaining(words), findsOneWidget);
        expect(ctx.isHighlighted(answer), isTrue);

        await ctx.back();
        await rest(ctx);
        expect(find.textContaining('0.2.0'), findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('or it is said that there is no other one any longer', (tester) async {
      final ctx = await openOffered(tester);
      ctx.releases!.newest = newRelease('0.1.1');
      await ctx.press([select]);
      await ctx.shoot('new_version_withdrawn');

      expect(find.text("Everyfin 0.2.0 isn't installed"), findsOneWidget);
      expect(find.textContaining('It has been withdrawn'), findsOneWidget);
      expect(ctx.isHighlighted('OK'), isTrue);

      await ctx.press([select]);
      await rest(ctx);
      expect(find.textContaining('0.2.0'), findsNothing);
      expect(installer.log, ['clear']);
      await ctx.finish();
    });

    for (final (what, isPermitted, goAway, isAsked) in <(String, bool, void Function(WidgetTester), bool)>[
      (
        'the system took nothing and asked nothing',
        true,
        (_) => installer.answer.complete(InstallProblem.failed),
        true,
      ),
      (
        'the question of the system lay over the app',
        true,
        (tester) {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          installer.answer.complete(InstallProblem.declined);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        },
        true,
      ),
      (
        'the settings lay beside the app',
        false,
        (tester) => [
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ].forEach(tester.binding.handleAppLifecycleStateChanged),
        true,
      ),
      ('the settings are what somebody went to', false, (_) {}, false),
      ('the question of the system is what hid the app', true, (_) {}, false),
    ]) {
      testWidgets('and ${isAsked ? 'a' : 'no'} PIN is asked for afterwards when $what', (tester) async {
        final ctx = await openOffered(tester);
        final accounts = ctx.services.accounts;
        await accounts.update(accounts.active.value!, (known) => known.copyWith(pin: () => '1234'));
        installer.isOwnerWilling = isPermitted;
        await ctx.press([select, if (!isPermitted) select]);
        expect(installer.log.last, isPermitted ? 'install' : 'ask');

        goAway(tester);
        await ctx.settle();
        hideApp(tester);
        await ctx.settle(const Duration(minutes: 2));
        if (!installer.answer.isCompleted) {
          installer.answer.complete(InstallProblem.declined);
          await ctx.settle();
        }
        showApp(tester);
        await ctx.settle();

        expect(accounts.active.value, isAsked ? isNull : isNotNull);
        await ctx.finish();
      });
    }

    testWidgets('at another try, after the line broke', (tester) async {
      final ctx = await openOffered(tester);
      final bytes = ctx.releases!.bytes;
      ctx.releases!.bytes = () => Stream.error(const ReleasesUnavailable('Gone'));
      await ctx.press([select]);
      expect(find.textContaining('The internet went away'), findsOneWidget);

      ctx.releases!.bytes = bytes;
      await ctx.press([select]);
      await finishInstalled(ctx);
    });
  });

  group('the page about the app', () {
    testWidgets('looks for a new version when somebody wants to know', (tester) async {
      final ctx = await open(tester);
      ctx.releases!.newest = null;

      await ctx.openSettings('About Everyfin');
      expect(find.text('Not looked yet'), findsOneWidget);
      expect(ctx.releases!.questions, 0);

      await ctx.press([select]);
      await ctx.shoot('new_version_about_newest');
      expect(find.textContaining('This is the newest. Looked on'), findsOneWidget);

      ctx.releases!.newest = newRelease('0.2.0', news: _news);
      await ctx.press([select]);
      await ctx.shoot('new_version_about');
      expect(find.textContaining('0.2.0 is out. Looked on'), findsOneWidget);
      expect(ctx.isHighlighted('Look for a new version now'), isTrue);

      await ctx.press([down, select]);
      expect(find.textContaining(_news), findsWidgets);
      expect(ctx.isHighlighted('Install'), isTrue);
      await ctx.finish();
    });

    testWidgets('says in local time when it looked before the app was started', (tester) async {
      final PosixClock clock = Platform.isMacOS ? AppleClock() : LinuxClock();
      clock.setTimeZone(timeZones['new_york']);
      addTearDown(() => clock.setTimeZone(null));

      for (final (newest, words) in [
        (newRelease('0.2.0'), '0.2.0 is out. Looked on 1 July 2026, 08:00'),
        (newRelease('0.1.1'), 'This is the newest. Looked on 1 July 2026, 08:00'),
      ]) {
        final ctx = TestContext(tester, const {})..releases = FakeReleases();
        ctx.platform
          ..versionWay = const VersionTold()
          ..store.values['new_version'] = jsonEncode({'lookedAt': '2026-07-01T12:00:00Z', 'newest': newest.toJson()});
        await ctx.start();

        await ctx.openSettings('About Everyfin');
        expect(find.text(words), findsOneWidget);
        await ctx.finish();
      }
      // Windows has one time zone for all programs.
    }, skip: Platform.isWindows);

    testWidgets('says when nobody answers', (tester) async {
      final ctx = await open(tester);
      ctx.releases!.problem = const ReleasesUnavailable('No line');

      await ctx.openSettings('About Everyfin');
      await ctx.press([select]);
      expect(find.text("GitHub didn't answer. Try again later"), findsOneWidget);
      await ctx.finish();
    });

    for (final (what, arrange) in <(String, void Function(TestContext))>[
      ('came from a shop', (ctx) => ctx.platform.versionWay = null),
      ('is made for development', (ctx) => ctx.releases = null),
    ]) {
      testWidgets('says nothing of new versions in one that $what', (tester) async {
        final ctx = TestContext(tester, const {})..releases = FakeReleases(newRelease('0.2.0'));
        arrange(ctx);
        await ctx.start();
        await rest(ctx);

        await ctx.openSettings('About Everyfin');
        expect(find.text('Look for a new version now'), findsNothing);
        expect(find.byType(PlayerScreen), findsNothing);
        expect(ctx.releases?.questions ?? 0, 0);
        await ctx.finish();
      });
    }
  });
}
