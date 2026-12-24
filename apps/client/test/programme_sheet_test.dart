import 'package:client/components/button_tiles.dart';
import 'package:client/components/channel_logo.dart';
import 'package:client/components/pressable.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/programme_sheet.dart';
import 'package:client/screens/live_tv/programme_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'guide_place.dart';
import 'harness.dart';
import 'live_tv_server.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

void main() {
  late LiveTvServer server;

  Finder inSheet(String text) => find.descendant(of: find.byType(ProgrammeSheet), matching: find.text(text));

  Finder inSheetWith(String text) =>
      find.descendant(of: find.byType(ProgrammeSheet), matching: find.textContaining(text));

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  /// Taps what is on [channel] so long after the page was opened.
  Future<void> tapAt(TestContext ctx, int channel, Duration after) async {
    await ctx.fingers.tap(GuideOnScreen(ctx.tester).at(channel, server.start.add(after)));
    await ctx.settle();
  }

  List<String> opened(TestContext ctx) => [
    for (final request in ctx.server.requests)
      if (request.uri.path.endsWith('/PlaybackInfo')) request.uri.pathSegments[1],
  ];

  const now = Duration(minutes: 5);
  const later = Duration(minutes: 65);

  group('a finger on what is on', () {
    testWidgets('opens its sheet, and only the button watches it', (tester) async {
      server = LiveTvServer(tester);
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

      await tapAt(ctx, 2, now);
      expect(inSheet('Show 2-0'), findsOneWidget);
      expect(inSheet('2  Channel 2'), findsOneWidget);
      expect(inSheetWith(t('time_left', {'time': '49m'})), findsOneWidget);
      expect(inSheet(t('record')), findsOneWidget);
      expect(inSheet(t('watch_from_start')), findsNothing, reason: 'Nothing records it');
      expect(opened(ctx), isEmpty);
      expectTargets(tester);

      await tap(ctx, inSheet(t('watch_it_live')));
      expect(find.byType(ProgrammeSheet), findsNothing);
      expect(opened(ctx), ['c2']);
      await ctx.finish();
    });

    testWidgets('has the recording from the beginning, and says since when there is one', (tester) async {
      server = LiveTvServer(tester);
      server.record();
      final since = server.start.subtract(const Duration(minutes: 12));
      server.context.server.answers['GET /LiveTv/Recordings'] = newPage([
        {...newRecording(server), 'DateCreated': since.toUtc().toIso8601String()},
      ]);
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

      await tapAt(ctx, 2, now);
      expect(inSheetWith(t('recording_now')), findsOneWidget);
      expect(inSheet(t('watch_it_live')), findsOneWidget);
      expect(inSheet(t('recorded_since', {'time': '23:48'})), findsOneWidget);
      expect(inSheet(t('recording_stop')), findsOneWidget);
      expect(inSheet(t('record')), findsNothing);
      expectTargets(tester);

      await tap(ctx, inSheet(t('watch_from_start')));
      expect(opened(ctx), ['r1']);
      await ctx.finish();
    });

    testWidgets('has its sheet also when the server says no more about it', (tester) async {
      server = LiveTvServer(tester, answers: {'GET $guidePath/2-0': 500});
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

      await tapAt(ctx, 2, now);
      expect(inSheet('Show 2-0'), findsOneWidget);
      await tap(ctx, inSheet(t('watch_it_live')));
      expect(opened(ctx), ['c2']);
      await ctx.finish();
    });

    testWidgets('offers no more than someone may do', (tester) async {
      server = LiveTvServer(
        tester,
        answers: {
          'GET /Users/Me': {
            'Id': 'u1',
            'Policy': {'EnableLiveTvAccess': true, 'EnableMediaPlayback': false},
          },
        },
      );
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

      await tapAt(ctx, 2, now);
      expect(inSheet(t('watch_it_live')), findsNothing);
      expect(inSheet(t('record')), findsNothing);
      await tap(ctx, inSheet(t('open_details')));
      expect(find.byType(ProgrammeScreen), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has the recording at its foot for who may record and not watch', (tester) async {
      server = LiveTvServer(
        tester,
        answers: {
          'GET /Users/Me': {
            'Id': 'u1',
            'Policy': {'EnableLiveTvAccess': true, 'EnableLiveTvManagement': true, 'EnableMediaPlayback': false},
          },
        },
      );
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

      await tapAt(ctx, 2, now);
      expect(inSheet(t('watch_it_live')), findsNothing);
      expect(ctx.choices.first, t('record'));
      expect(tester.widget<BroadButton>(find.byType(BroadButton)).label, t('record'));
      await ctx.finish();
    });

    testWidgets('sees it end while the sheet is open', (tester) async {
      server = LiveTvServer(tester);
      final change = server.start.add(const Duration(minutes: 3)).toUtc().toIso8601String();
      server.changed.addAll({
        '2-0': {'EndDate': change},
        '2-1': {'StartDate': change},
      });
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);
      await tapAt(ctx, 2, const Duration(minutes: 1));
      expect(inSheet(t('watch_it_live')), findsOneWidget);

      await ctx.settle(const Duration(minutes: 4));
      expect(inSheetWith(t('programme_ended')), findsOneWidget);
      expect(inSheet(t('watch_it_live')), findsNothing);
      expect(inSheet(t('record')), findsNothing);
      expect(inSheet(t('open_details')), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('a finger on what comes later has the time it begins, and records it', (tester) async {
    server = LiveTvServer(tester);
    final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

    await tapAt(ctx, 3, later);
    expect(inSheet('Show 3-1'), findsOneWidget);
    expect(inSheetWith('00:50 – 01:50'), findsOneWidget);
    expect(inSheet(t('watch_it_live')), findsNothing);
    final button = find.descendant(of: find.byType(ProgrammeSheet), matching: find.byType(Pressable));
    expect(tester.getRect(find.ancestor(of: inSheet(t('record')), matching: button)).width, greaterThan(300));

    await tap(ctx, inSheet(t('record')));
    expect(server.bodies('POST', timersPath), hasLength(1));
    expect(find.byType(ProgrammeSheet), findsNothing);
    expect(opened(ctx), isEmpty);
    await ctx.finish();
  });

  testWidgets('a finger on a logo watches at once, and one that stays there opens the menu', (tester) async {
    server = LiveTvServer(tester);
    final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);
    final logo = find.byType(ChannelLogo).at(2);

    await ctx.fingers.hold(tester.getCenter(logo));
    await ctx.settle();
    expect(find.text(t('channel_programmes')), findsOneWidget);
    expect(opened(ctx), isEmpty);
    await ctx.back();
    await ctx.settle();

    await tap(ctx, logo);
    expect(opened(ctx), ['c3']);
    await ctx.finish();
  });

  testWidgets('the keys watch what is on without a sheet, as they do on a TV', (tester) async {
    server = LiveTvServer(tester);
    final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

    await ctx.press([down, select]);
    expect(find.byType(ProgrammeSheet), findsNothing);
    expect(opened(ctx), ['c2']);
    await ctx.finish();
  });

  testWidgets('what is planned has the same sheet for a finger, and its page for the keys', (tester) async {
    server = LiveTvServer(tester);
    server.changed['2-2'] = {'TimerId': 't2-2'};
    server.context.server.answers['GET $timersPath'] = (ApiRequest request) =>
        newPage([if (request.uri.queryParameters['isActive'] != 'true') newTimer(server, '2-2')]);
    final ctx = await server.open(tab: LiveTvTab.schedule, phone: _phone, edges: _edges);

    await tap(ctx, find.text('Show 2-2'));
    expect(inSheet(t('recording_cancel')), findsOneWidget);
    expect(inSheet(t('watch_it_live')), findsNothing);
    await ctx.back();
    await ctx.settle();

    await ctx.press([select]);
    expect(find.byType(ProgrammeSheet), findsNothing);
    expect(find.byType(ProgrammeScreen), findsOneWidget);
    await ctx.finish();
  });

  for (final (name, phone, edges, textScale) in [
    ('lying', const Size(844, 390), const EdgeInsets.only(left: 59, right: 59, bottom: 21), 1.0),
    ('small', const Size(360, 640), const EdgeInsets.only(top: 24, bottom: 24), 1.0),
    ('with the largest texts', _phone, _edges, 2.0),
    ('of a tablet', const Size(820, 1180), const EdgeInsets.only(top: 24, bottom: 20), 1.0),
  ]) {
    testWidgets('everything on the sheet has room on a screen $name', (tester) async {
      server = LiveTvServer(
        tester,
        answers: {
          'GET $guidePath/2-0': {
            ...newProgramme('2-0', channel: 2, start: DateTime(2014, 12, 31, 23, 50), end: DateTime(2015, 1, 1, 0, 50)),
            'Overview': 'What it is about, at some length. ' * 20,
          },
        },
      );
      server.record();
      final ctx = await server.open(tab: LiveTvTab.guide, phone: phone, edges: edges);
      setDevice(tester, edges: edges, textScale: textScale);
      await ctx.settle();

      await tapAt(ctx, 2, now);
      expectTargets(tester);
      expect(tester.getRect(inSheet(t('watch_it_live'))).bottom, lessThan(phone.height - edges.bottom));
      await ctx.shoot('programme-sheet $name');
      await ctx.finish();
    });
  }

  group('a programme', () {
    /// One of 12 hours, one of 5 minutes, and one that goes on until two in the morning.
    LiveTvServer newOddServer(WidgetTester tester) {
      final midnight = DateTime(2015, 1, 2);
      DateTime at(int hour, [int minute = 0]) => DateTime(2015, 1, 1, hour, minute);
      final shows = [
        newProgramme('long', start: at(20), end: at(32)),
        newProgramme('before', channel: 2, start: at(20), end: at(21)),
        newProgramme('short', channel: 2, start: at(21), end: at(21, 5)),
        newProgramme('after', channel: 2, start: at(21, 5), end: at(23)),
        newProgramme('late', channel: 2, start: at(23), end: midnight.add(const Duration(hours: 2))),
      ];
      return LiveTvServer(
        tester,
        ahead: at(20, 40).difference(tester.binding.clock.now()),
        answers: {'POST $guidePath': newPage(shows), for (final show in shows) 'GET $guidePath/${show['Id']}': show},
      );
    }

    testWidgets('of five minutes can be met with a finger', (tester) async {
      server = newOddServer(tester);
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

      await tapAt(ctx, 2, const Duration(minutes: 22, seconds: 30));
      expect(inSheet('Show short'), findsOneWidget);
      expect(inSheetWith(' · 5m'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('of twelve hours can be met long after its beginning', (tester) async {
      server = newOddServer(tester);
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);
      final guide = GuideOnScreen(tester);
      final before = guide.view.time;

      await ctx.fingers.pull(const Offset(370, 500), const Offset(100, 500));
      await ctx.settle();
      expect(guide.view.time, greaterThan(before));
      await ctx.fingers.tap(guide.place.topRight + const Offset(-20, 20));
      await ctx.settle();
      expect(inSheet('Show long'), findsOneWidget);
      expect(inSheet(t('watch_it_live')), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('that goes on past midnight says when it ends', (tester) async {
      server = newOddServer(tester);
      final ctx = await server.open(tab: LiveTvTab.guide, phone: _phone, edges: _edges);

      await ctx.fingers.throwAcross(const Offset(370, 500), const Offset(250, 500));
      await ctx.settle(const Duration(seconds: 3));
      await tapAt(ctx, 2, DateTime(2015, 1, 2, 0, 30).difference(server.start));
      expect(inSheet('Show late'), findsOneWidget);
      expect(inSheetWith('23:00 – 02:00'), findsOneWidget);
      await ctx.finish();
    });
  });
}
