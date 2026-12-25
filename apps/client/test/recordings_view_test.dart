import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/line_mouse.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/channel_screen.dart';
import 'package:client/screens/live_tv/programme_screen.dart';
import 'package:client/screens/live_tv/programme_sheet.dart';
import 'package:client/screens/player/timeline.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'live_tv_server.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

void main() {
  /// Channel 2 records what is on, and says so.
  LiveTvServer newServer(WidgetTester tester, {int running = 1}) {
    final server = LiveTvServer(tester)..record();
    server.context.server.answers['GET $timersPath'] = (ApiRequest request) => newPage([
      if (request.uri.queryParameters['isActive'] == 'true')
        for (var channel = 2; channel < 2 + running; channel++)
          newTimer(server, '$channel-0', extra: {'Status': 'InProgress'}),
    ]);
    return server;
  }

  Future<TestContext> open(
    LiveTvServer server, {
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
    LiveTvTab tab = LiveTvTab.recordings,
  }) async {
    final ctx = await server.open(tab: tab, phone: phone, edges: edges);
    setDevice(ctx.tester, edges: edges, textScale: textScale);
    ctx.services.hands!.useFinger();
    await ctx.settle();
    return ctx;
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  List<String> opened(TestContext ctx) => [
    for (final request in ctx.server.requests)
      if (request.uri.path.endsWith('/PlaybackInfo')) request.uri.pathSegments[1],
  ];

  group('what is being recorded', () {
    testWidgets('stands first, with its beginning and with what is on now one tap away', (tester) async {
      final ctx = await open(newServer(tester));
      expect(find.text(t('recording_now')), findsOneWidget);
      expect(find.text('Channel 2 · ${t('time_left', {'time': '49m'})}'), findsOneWidget);
      expect(tester.getCenter(find.text('Show 2-0')).dy, lessThan(tester.getTopLeft(find.byType(ItemCard).first).dy));
      expectTargets(tester);

      await tap(ctx, find.text(t('watch_from_start')));
      expect(opened(ctx), ['r1']);
      await ctx.finish();
    });

    testWidgets('leads to its channel', (tester) async {
      final ctx = await open(newServer(tester));

      await tap(ctx, find.text(t('watch_live')));
      expect(opened(ctx), ['c2']);
      await ctx.finish();
    });

    testWidgets('tells the rest on its sheet, and can be stopped there', (tester) async {
      final server = newServer(tester);
      final ctx = await open(server);

      await tap(ctx, find.text('Show 2-0'));
      expect(find.byType(ProgrammeSheet), findsOneWidget);
      expect(opened(ctx), isEmpty);
      await tap(ctx, find.text(t('recording_stop')));
      expect(find.text(t('recording_stop_question')), findsOneWidget);
      expect(server.bodies('DELETE', '$timersPath/t2-0'), isEmpty);
      await ctx.finish();
    });

    testWidgets('can be pulled along, and is live again with one tap', (tester) async {
      final server = newServer(tester);
      // Twenty minutes have come in so far.
      server.context.platform.relay = FakeRelay()..pieces = 400;
      const lying = Size(844, 390);
      final ctx = await open(server, phone: lying, edges: const EdgeInsets.only(left: 59, right: 59, bottom: 21));
      final playback = ctx.session.player.playback;
      Offset at(Duration time) {
        final line = tester.getRect(find.byType(LineMouse));
        final span = tester.widget<TimelineTrack>(find.byType(TimelineTrack)).span;
        return Offset(line.left + line.width * span.shareOf(time), line.center.dy);
      }

      await tap(ctx, find.text(t('watch_from_start')));
      await ctx.settle(const Duration(seconds: 2));
      expect(playback.isAtLive, isFalse, reason: 'It begins at its beginning');

      await ctx.fingers.tap(lying.center(Offset.zero));
      await ctx.settle();
      await ctx.fingers.pull(at(const Duration(minutes: 1)), at(const Duration(minutes: 10)));
      await ctx.settle();
      expect(playback.position.value.inMinutes, closeTo(10, 1));
      expect(playback.isAtLive, isFalse);
      await tap(ctx, find.text(t('go_to_live')));
      expect(playback.isAtLive, isTrue);
      await ctx.finish();
    });

    testWidgets('comes and goes by itself', (tester) async {
      final server = LiveTvServer(tester);
      final ctx = await open(server);
      expect(find.text(t('recording_now')), findsNothing);

      server.record();
      ctx.server.answers['GET $timersPath'] = newPage([
        newTimer(server, '2-0', extra: {'Status': 'InProgress'}),
      ]);
      await server.say(SessionMessageType.timerCreated);
      expect(find.text('Show 2-0'), findsOneWidget);

      ctx.server.answers['GET $timersPath'] = newPage(const []);
      await server.say(SessionMessageType.timerCancelled);
      expect(find.text(t('recording_now')), findsNothing);
      await ctx.finish();
    });

    for (final (tab, choice, page) in [
      (LiveTvTab.recordings, 'open_details', ProgrammeScreen),
      (LiveTvTab.schedule, 'channel_open', ChannelScreen),
    ]) {
      testWidgets('leaves its sheet open when it goes from ${tab.name}, and that still leads on', (tester) async {
        final server = newServer(tester);
        final ctx = await open(server, tab: tab);
        await tap(ctx, find.text('Show 2-0'));

        server.changed.remove('2-0');
        ctx.server.answers['GET $timersPath'] = newPage(const []);
        await server.say(SessionMessageType.timerCancelled);
        await ctx.settle(const Duration(minutes: 1));
        final sheet = find.byType(ProgrammeSheet);
        expect(find.text('Show 2-0'), findsOneWidget, reason: 'Its row is gone');
        expect(find.descendant(of: sheet, matching: find.text('Show 2-0')), findsOneWidget);

        await tap(ctx, find.text(t(choice)));
        expect(sheet, findsNothing);
        expect(find.byType(page), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('leaves its menu open for the keys as well, and that still leads on', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open(tab: LiveTvTab.schedule);
      await ctx.hold(select);
      await ctx.settle();

      server.changed.remove('2-0');
      ctx.server.answers['GET $timersPath'] = newPage(const []);
      await server.say(SessionMessageType.timerCancelled);
      expect(find.text(t('schedule_empty')), findsOneWidget);
      await ctx.press([for (var i = ctx.choices.indexOf(t('open_details')); i > 0; i--) down, select]);

      expect(find.byType(ProgrammeScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('goes when it is over, though nobody says so', (tester) async {
      final server = newServer(tester);
      final ctx = await open(server);

      ctx.server.answers['GET $timersPath'] = newPage(const []);
      await server.pass(const Duration(minutes: 48));
      expect(find.text(t('recording_now')), findsOneWidget);
      await server.pass(const Duration(minutes: 3));
      expect(find.text(t('recording_now')), findsNothing);
      await ctx.finish();
    });

    testWidgets('can be stopped with the keys too, in a window with little room', (tester) async {
      final ctx = await newServer(tester).open(tab: LiveTvTab.recordings, window: const Size(900, 700));

      await ctx.hold(select);
      await ctx.settle();
      expect(ctx.choices, contains(t('recording_stop')));
      expect(opened(ctx), isEmpty);
      await ctx.back();

      await ctx.press([down, select]);
      expect(opened(ctx), ['r1']);
      await ctx.finish();
    });

    testWidgets('opens its page with the keys', (tester) async {
      final ctx = await newServer(tester).open(tab: LiveTvTab.recordings, window: const Size(900, 700));
      await ctx.shoot('recordings window');

      await ctx.press([select]);
      expect(find.byType(ProgrammeScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has its menu for who may record and not watch', (tester) async {
      final server = newServer(tester);
      server.context.server.answers['GET /Users/Me'] = {
        'Id': 'u1',
        'Policy': {'EnableLiveTvAccess': true, 'EnableLiveTvManagement': true, 'EnableMediaPlayback': false},
      };
      final ctx = await server.open(tab: LiveTvTab.recordings, window: const Size(900, 700));
      expect(find.text(t('watch_from_start')), findsNothing);

      await ctx.hold(select);
      await ctx.settle();
      expect(ctx.choices, contains(t('recording_stop')));
      await ctx.back();
      await ctx.press([down]);
      expect(tester.widget<ShelfTitle>(find.widgetWithText(ShelfTitle, t('recorded'))).isActive, isTrue);
      await ctx.finish();
    });

    testWidgets('is a card on a television, and asked for once', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open(tab: LiveTvTab.recordings);

      expect(find.text(t('watch_live')), findsNothing);
      expect(ctx.server.requests.where((it) => it.uri.path == timersPath), hasLength(1));
      await ctx.finish();
    });

    testWidgets('hides nothing else when the server does not say', (tester) async {
      final server = newServer(tester);
      server.context.server.answers['GET $timersPath'] = 500;
      final ctx = await open(server);

      expect(find.text('Film 1'), findsWidgets);
      expect(find.text(t('recording_now')), findsNothing);
      await ctx.finish();
    });

    group('that the server did not tell of at first', () {
      Future<TestContext> openWithout(WidgetTester tester, Object answer) async {
        final server = newServer(tester);
        final answers = server.context.server.answers;
        final right = answers['GET $timersPath'];
        answers['GET $timersPath'] = answer;
        final ctx = await open(server);
        expect(find.text(t('recording_now')), findsNothing);
        answers['GET $timersPath'] = right;
        return ctx;
      }

      testWidgets('comes by itself once it answers', (tester) async {
        final ctx = await openWithout(tester, const ServerUnreachable('busy'));

        await ctx.settle(retryDelay);
        expect(find.text('Show 2-0'), findsOneWidget);
        await ctx.finish();
      });

      testWidgets('comes when the page is pulled down', (tester) async {
        final ctx = await openWithout(tester, 500);

        await ctx.fingers.pull(const Offset(200, 300), const Offset(200, 700));
        await ctx.settle();
        expect(find.text('Show 2-0'), findsOneWidget);
        await ctx.finish();
      });

      testWidgets('is not asked for again and again behind another place', (tester) async {
        final server = newServer(tester);
        server.context.server.answers['GET $timersPath'] = const ServerUnreachable('busy');
        final ctx = await open(server);
        await tap(ctx, find.text(t('home')).last);
        final before = ctx.server.requests.length;

        await server.pass(const Duration(minutes: 5));
        expect(server.askedSince(before), isEmpty);
        await ctx.finish();
      });
    });

    testWidgets('stays away when an answer from before it was over comes late', (tester) async {
      final server = newServer(tester);
      final late = Completer<Object?>();
      final answers = server.context.server.answers;
      final running = newTimer(server, '2-0', extra: {'Status': 'InProgress'});
      answers['GET $timersPath'] = late;
      final ctx = await open(server);

      answers['GET $timersPath'] = newPage(const []);
      await server.say(SessionMessageType.timerCancelled);
      late.complete(newPage([running]));
      await ctx.settle();
      expect(find.text('Show 2-0'), findsNothing);
      await ctx.finish();
    });

    testWidgets('says what it is once for several', (tester) async {
      final ctx = await open(newServer(tester, running: 3));

      expect(find.text(t('recording_now')), findsOneWidget);
      expect(find.text(t('watch_from_start')), findsNWidgets(3));
      await ctx.finish();
    });
  });

  for (final (name, phone, edges, textScale) in [
    ('lying', const Size(844, 390), const EdgeInsets.only(left: 59, right: 59, bottom: 21), 1.0),
    ('small', const Size(360, 640), const EdgeInsets.only(top: 24, bottom: 24), 1.0),
    ('with the largest texts', _phone, _edges, 2.0),
  ]) {
    testWidgets('everything about it has room on a screen $name', (tester) async {
      final ctx = await open(newServer(tester), phone: phone, edges: edges, textScale: textScale);

      expectTargets(tester);
      await ctx.shoot('recordings $name');
      await ctx.finish();
    });
  }
}
