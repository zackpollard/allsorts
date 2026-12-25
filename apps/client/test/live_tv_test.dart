import 'package:client/components/item_card.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/row_list.dart';
import 'package:client/components/setting_list.dart';
import 'package:client/components/tabbed_view.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/screens/live_tv/channels_view.dart';
import 'package:client/screens/live_tv/guide_view.dart';
import 'package:client/screens/live_tv/schedule_view.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'guide_place.dart';
import 'harness.dart';
import 'live_tv_server.dart';

Finder card(String name) => find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.name == name);

void main() {
  group('without a choice', () {
    for (final (name, screen, first) in [
      ('a phone', const Size(390, 844), LiveTvTab.channels),
      ('one that lies', const Size(844, 390), LiveTvTab.channels),
      ('a tablet', const Size(820, 1180), LiveTvTab.guide),
    ]) {
      testWidgets('starts on ${first.name} on $name', (tester) async {
        final ctx = await LiveTvServer(tester).open(phone: screen);

        expect(tester.widget<TabbedView>(find.byType(TabbedView)).tabs.first.id, first.id);
        expect(find.byType(first == LiveTvTab.guide ? GuideView : ChannelsView), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('a phone that is turned stays on the same part', (tester) async {
      final ctx = await LiveTvServer(tester).open(phone: const Size(390, 844), tab: LiveTvTab.schedule);

      tester.view.physicalSize = const Size(1180, 820) * tester.view.devicePixelRatio;
      await ctx.settle();
      expect(tester.widget<TabbedView>(find.byType(TabbedView)).tabs.first.id, LiveTvTab.guide.id);
      expect(find.byType(ScheduleView), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a guide that is turned with the phone stays at its hour', (tester) async {
      final ctx = await LiveTvServer(tester).open(phone: const Size(390, 844), tab: LiveTvTab.guide);
      final place = GuideOnScreen(tester).place.center;
      await ctx.fingers.pull(place, place - const Offset(180, 0));
      await ctx.settle();
      final time = GuideOnScreen(tester).view.time;
      expect(time, greaterThan(ctx.session.liveTv.now().millisecondsSinceEpoch));

      for (final screen in const [Size(844, 390), Size(390, 844)]) {
        tester.view.physicalSize = screen * tester.view.devicePixelRatio;
        await ctx.settle();
        expect(GuideOnScreen(tester).view.time, time);
      }
      await ctx.finish();
    });

    testWidgets('the settings say so, and what someone chooses there counts everywhere', (tester) async {
      final ctx = await LiveTvServer(
        tester,
        answers: const {
          'GET /DisplayPreferences/usersettings': <String, Object?>{},
          'POST /DisplayPreferences/usersettings': 204,
        },
      ).open(phone: const Size(390, 844));
      final landing = ctx.session.liveTv.settings.landing;
      Future<void> tap(Finder what) async {
        await tester.ensureVisible(what);
        await ctx.settle();
        await ctx.fingers.tap(tester.getCenter(what));
        await ctx.settle();
      }

      await tap(find.descendant(of: find.byType(ChannelsView), matching: find.byIcon(AppIcons.settings)));
      final row = find.ancestor(of: find.text(t('live_tv_opens_on')), matching: find.byType(Pressable));
      expect(find.descendant(of: row, matching: find.text(t('channels'))), findsOneWidget);
      expect(landing.value, isNull);

      await tap(row);
      await tap(find.descendant(of: find.byType(OptionList<LiveTvTab>), matching: find.text(t('guide'))));
      expect(landing.value, LiveTvTab.guide);
      await ctx.finish();
    });
  });

  testWidgets('starts on the tab someone chose', (tester) async {
    final server = LiveTvServer(
      tester,
      answers: const {
        'GET /DisplayPreferences/usersettings': {
          'CustomPrefs': {'landing-livetv': 'channels'},
        },
      },
    );
    final ctx = await server.open();

    expect(highlighted(tester), 'Channel 1');
    await ctx.finish();
  });

  for (final (textScale, name) in [(1.3, 'the guide'), (2.0, 'the list of channels, because its texts stay small')]) {
    testWidgets('someone who chose the guide gets $name with texts of $textScale', (tester) async {
      final server = LiveTvServer(
        tester,
        answers: const {
          'GET /DisplayPreferences/usersettings': {
            'CustomPrefs': {'landing-livetv': 'guide'},
          },
        },
      );
      final ctx = await server.open(phone: const Size(390, 844), textScale: textScale);
      final isLarge = textScale == 2;
      expect(GuideOnScreen.finder, isLarge ? findsNothing : findsOneWidget);
      expect(find.byType(ChannelsView), isLarge ? findsOneWidget : findsNothing);

      // It is still there for whoever asks for it.
      await ctx.fingers.tap(tester.getCenter(find.text(t('guide'))));
      await ctx.settle();
      expect(GuideOnScreen.finder, findsOneWidget);
      await ctx.finish();
    });
  }

  group('channels', () {
    testWidgets('show what is on, and what comes next', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels);

      expect(highlighted(tester), 'Channel 1');
      expect(find.text('Show 1-0'), findsOneWidget);
      expect(find.textContaining('Show 1-1'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('select watches one, and coming back finds it again', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels);

      await ctx.press([down, down, select]);
      expect(ctx.server.to('/Items/c3/PlaybackInfo'), hasLength(1));

      await ctx.back();
      await ctx.back();
      expect(highlighted(tester), 'Channel 3');
      await ctx.finish();
    });

    testWidgets('typing a number moves to it', (tester) async {
      final ctx = await LiveTvServer(tester, channels: 300).open(tab: LiveTvTab.channels);

      await ctx.press(digits('250'));
      await ctx.settle(const Duration(seconds: 3));

      expect(highlighted(tester), 'Channel 250');
      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });

    testWidgets('typing a number works from the buttons above as well', (tester) async {
      final ctx = await LiveTvServer(tester, channels: 300).open(tab: LiveTvTab.channels);
      await ctx.press([up]);

      await ctx.press(digits('250'));
      await ctx.settle(const Duration(seconds: 3));
      expect(highlighted(tester), 'Channel 250');

      await ctx.press([down]);
      expect(highlighted(tester), 'Channel 251');
      await ctx.finish();
    });

    testWidgets('typing a number says so when the server does not answer', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels);
      ctx.server.answers['GET /LiveTv/Channels'] = const ServerUnreachable('down');

      await ctx.press(digits('5'));
      expect(find.text(t('error_server_unreachable')), findsOneWidget);
      await ctx.settle(const Duration(seconds: 3));

      expect(find.text(t('error_server_unreachable')), findsNothing);
      expect(highlighted(tester), 'Channel 1');
      await ctx.finish();
    });

    testWidgets('have a page with everything that is coming', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels);

      await ctx.press([down]);
      await ctx.hold(select);
      await ctx.press([down, down, select]);
      expect(find.text(t('watch')), findsOneWidget);
      expect(find.text('Show 2-3'), findsOneWidget);

      await ctx.press([right, down, select]);
      expect(find.text('Show 2-1'), findsOneWidget);
      expect(find.text(t('record')), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('a long list of channels shows where the remote is before the channels are there', (tester) async {
    final server = LiveTvServer(tester, channels: 250);
    final ctx = await server.open(tab: LiveTvTab.channels);
    final answer = ctx.server.answers['GET /LiveTv/Channels'];
    ctx.server.answers['GET /LiveTv/Channels'] = 500;

    await ctx.press([for (var i = 0; i < 20; i++) LogicalKeyboardKey.channelDown]);
    expect(tester.widgetList<EmptyRow>(find.byType(EmptyRow)).where((row) => row.isFocused), hasLength(1));
    ctx.server.answers['GET /LiveTv/Channels'] = answer;
    await ctx.press([select]);

    expect(highlighted(tester), 'Channel 121');
    expect(find.byType(EmptyRow), findsNothing);
    await ctx.finish();
  });

  group('programmes', () {
    LiveTvServer newFullServer(WidgetTester tester) {
      final server = LiveTvServer(tester);
      final programmes = [
        for (var i = 0; i < 40; i++)
          {
            ...server.newShow(1, 1),
            'Id': 'x$i',
            'Name': 'Film $i',
            'Genres': ['Western'],
          },
      ];
      server.context.server.answers['GET $guidePath'] = (ApiRequest request) =>
          newPage(programmes.take(int.parse(request.uri.queryParameters['limit']!)).toList(), total: 40);
      return server;
    }

    testWidgets('come in rows, without the empty ones', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.programmes);

      expect(find.text(t('on_now')), findsNothing);
      expect(find.text(t('films')), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('select watches one that is on, and tells about one that comes later', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.programmes);

      await ctx.press([right, select]);
      expect(find.text(t('record')), findsOneWidget);
      await ctx.back();

      await ctx.press([left, select]);
      expect(ctx.server.to('/Items/c1/PlaybackInfo'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('a full row leads to the whole list, in any order and of any genre', (tester) async {
      final server = newFullServer(tester);
      final ctx = await server.open(tab: LiveTvTab.programmes);

      await ctx.press([for (var i = 0; i < 20; i++) right, select]);
      expect(find.text(plural('items', 40)), findsOneWidget);

      await ctx.press([up, select]);
      await ctx.press([down, select]);
      expect(ctx.server.to(guidePath).last.uri.queryParametersAll['sortBy'], ['SortName', 'StartDate']);

      await ctx.press([right, select]);
      await ctx.press([down, select]);
      expect(ctx.server.to(guidePath).last.uri.queryParameters['genres'], 'Western');
      expect(find.text('Western'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a step in the whole list builds the two cards it is between', (tester) async {
      final ctx = await newFullServer(tester).open(tab: LiveTvTab.programmes);
      await ctx.press([for (var i = 0; i < 20; i++) right, select]);

      expect(await countBuilt<PictureCard>(() => ctx.press([right])), 2);
      await ctx.finish();
    });

    testWidgets('one that begins shows it, while nobody touches anything', (tester) async {
      final server = LiveTvServer(tester);
      final begins = server.start.add(const Duration(minutes: 3));
      server.context.server.answers['GET $guidePath'] = newPage([
        newProgramme('soon', start: begins, end: begins.add(const Duration(hours: 1))),
      ]);
      final ctx = await server.open(tab: LiveTvTab.programmes);
      expect(find.byType(ProgressLine), findsNothing);

      await ctx.settle(begins.difference(ctx.services.now()) + const Duration(seconds: 1));

      expect(find.byType(ProgressLine), findsWidgets);
      await ctx.finish();
    });
  });

  group('recordings', () {
    LiveTvServer newServer(WidgetTester tester) => LiveTvServer(tester)..record();

    testWidgets('show what runs apart from what is finished', (tester) async {
      final ctx = await newServer(tester).open(tab: LiveTvTab.recordings);

      expect(find.text(t('recording_now')), findsOneWidget);
      expect(card('Show 2-0'), findsOneWidget);
      expect(card('Film 1'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('show how far one that runs is, while nobody touches anything', (tester) async {
      final server = LiveTvServer(tester)..record();
      final ctx = await server.open(tab: LiveTvTab.recordings);
      double progress() => tester.widget<ProgressLine>(find.byType(ProgressLine)).progress;
      expect(progress(), closeTo(10 / 60, 0.01));

      await ctx.settle(const Duration(minutes: 4));

      expect(progress(), closeTo(14 / 60, 0.02));
      await ctx.finish();
    });

    testWidgets('select plays one that runs from its start', (tester) async {
      final ctx = await newServer(tester).open(tab: LiveTvTab.recordings);

      await ctx.press([select]);

      expect(ctx.server.to('/Items/r1/PlaybackInfo'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('holding select offers the channel as it is now, and stopping', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open(tab: LiveTvTab.recordings);

      await ctx.hold(select);
      expect(find.text(t('watch_live')), findsOneWidget);
      expect(find.text(t('watch_from_start')), findsOneWidget);

      await ctx.press([down, down, select]);
      expect(find.text(t('recording_stop_question')), findsOneWidget);
      expect(server.bodies('DELETE', '$timersPath/t2-0'), isEmpty);

      await ctx.press([right, select]);
      expect(server.bodies('DELETE', '$timersPath/t2-0'), hasLength(1));
      await ctx.settle(const Duration(seconds: 6));
      await ctx.finish();
    });

    testWidgets('the guide asks whether to start at the beginning', (tester) async {
      final ctx = await newServer(tester).open();

      await ctx.press([down, select]);
      expect(find.text(t('recording_running')), findsOneWidget);
      expect(ctx.platform.player.sessions, isEmpty);

      await ctx.press([right, select]);
      expect(ctx.server.to('/Items/r1/PlaybackInfo'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('say how to get some when there are none', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.recordings);

      expect(find.text(t('recordings_empty')), findsOneWidget);
      await ctx.press([up, left, down]);
      expect(highlighted(tester), 'Channel 1');
      await ctx.finish();
    });
  });

  group('the schedule', () {
    testWidgets('stays on its recording when others come above it', (tester) async {
      final server = LiveTvServer(tester);
      final answers = server.context.server.answers;
      Object? timers(List<String> programmes) =>
          (ApiRequest request) => newPage([
            if (request.uri.queryParameters['isActive'] == 'false')
              for (final programme in programmes) newTimer(server, programme),
          ]);
      answers['GET $timersPath'] = timers(['2-2', '3-3']);
      final ctx = await server.open(tab: LiveTvTab.schedule);
      await ctx.press([down]);
      expect(highlighted(tester), 'Show 3-3');

      answers['GET $timersPath'] = timers(['1-1', '2-2', '3-3']);
      await server.say(SessionMessageType.timerCreated);
      expect(find.text('Show 1-1'), findsOneWidget);
      expect(highlighted(tester), 'Show 3-3');

      answers['GET $timersPath'] = timers([]);
      await server.say(SessionMessageType.timerCancelled);
      expect(find.text(t('schedule_empty')), findsOneWidget);
      await ctx.press([up, right, down]);
      expect(find.text(t('rules_empty')), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('changes when a recording starts and ends', (tester) async {
      final server = LiveTvServer(tester);
      final timer = newTimer(server, '2-2');
      server.context.server.answers.addAll({
        'GET $timersPath': (ApiRequest request) =>
            newPage([if (request.uri.queryParameters['isActive'] == 'false') timer]),
        'GET $timersPath/t2-2': timer,
        'POST $timersPath/t2-2': 204,
      });
      final ctx = await server.open(tab: LiveTvTab.schedule);

      await ctx.hold(select);
      await ctx.press([down, select]);
      expect(find.byType(SettingList), findsOneWidget);

      await ctx.press([select]);
      await ctx.press([down, select]);
      final body = server.bodies('POST', '$timersPath/t2-2').single! as Map<String, Object?>;
      expect(body['ProgramId'], '2-2');
      expect(body['PrePaddingSeconds'], isPositive);
      await ctx.finish();
    });
  });

  group('series', () {
    LiveTvServer newServer(WidgetTester tester, {bool canRecord = true}) {
      final server = LiveTvServer(tester, canRecord: canRecord);
      final rule = {
        'Id': 's1',
        'Name': 'Night Boat',
        'ChannelName': 'Channel 2',
        'ChannelId': 'c2',
        'RecordAnyChannel': false,
        'RecordAnyTime': true,
        'RecordNewOnly': false,
        'StartDate': server.start.toUtc().toIso8601String(),
        'Priority': 7,
      };
      server.context.server.answers.addAll({
        'GET /LiveTv/SeriesTimers': newPage([rule]),
        'GET /LiveTv/SeriesTimers/s1': rule,
        'POST /LiveTv/SeriesTimers/s1': 204,
        'DELETE /LiveTv/SeriesTimers/s1': 204,
        'GET $timersPath': newPage([
          newTimer(server, '2-2', extra: {'SeriesTimerId': 's1'}),
        ]),
      });
      return server;
    }

    testWidgets('sends the whole rule back when one thing changes', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open(tab: LiveTvTab.series);
      expect(highlighted(tester), 'Night Boat');

      await ctx.press([select]);
      expect(find.text('Show 2-2'), findsOneWidget);

      await ctx.press([select]);
      await ctx.press([up, select]);
      final body = server.bodies('POST', '/LiveTv/SeriesTimers/s1').single! as Map<String, Object?>;
      expect(body['RecordNewOnly'], isTrue);
      expect(body['Priority'], 7);
      await ctx.finish();
    });

    testWidgets('has what is planned below the options on a phone, and all of it scrolls', (tester) async {
      final server = newServer(tester);
      server.context.server.answers['GET $timersPath'] = newPage([
        for (var channel = 1; channel <= 12; channel++) newTimer(server, '$channel-2', extra: {'SeriesTimerId': 's1'}),
      ]);
      const edges = EdgeInsets.only(top: 24, bottom: 24);
      final ctx = await server.open(tab: LiveTvTab.series, phone: const Size(360, 640), edges: edges);
      await ctx.fingers.tap(tester.getCenter(find.text('Night Boat')));
      await ctx.settle();
      expectTargets(tester);
      expect(find.text('Show 12-2').hitTestable(), findsNothing);

      final option = tester.getTopLeft(find.text(t('rule_episodes')));
      await ctx.fingers.pull(const Offset(180, 500), const Offset(180, 200));
      await ctx.settle();
      await ctx.shoot('series-rule');
      expect(find.text('Show 1-2').hitTestable(), findsOneWidget);
      if (find.text(t('rule_episodes')).evaluate().isNotEmpty) {
        expect(tester.getTopLeft(find.text(t('rule_episodes'))).dy, lessThan(option.dy - 200));
      }

      await ctx.finish();
    });

    testWidgets('goes from the options to what is planned and back with the keys of a small window', (tester) async {
      final ctx = await newServer(tester).open(tab: LiveTvTab.series, window: const Size(480, 700));
      await ctx.press([select]);

      await ctx.press([for (var i = 0; i < 8; i++) down]);
      expect(highlighted(tester), 'Show 2-2');
      await ctx.press([up, select]);
      expect(find.text(t('series_recording_cancel_question', {'name': 'Night Boat'})), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('asks before it ends one, and goes back', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open(tab: LiveTvTab.series);
      await ctx.press([select]);
      await ctx.press([for (var i = 0; i < 10; i++) down, select]);
      expect(find.text(t('series_recording_cancel_question', {'name': 'Night Boat'})), findsOneWidget);

      server.context.server.answers['GET /LiveTv/SeriesTimers'] = newPage(const []);
      await ctx.press([right, select]);

      expect(server.bodies('DELETE', '/LiveTv/SeriesTimers/s1'), hasLength(1));
      expect(find.text(t('rules_empty')), findsOneWidget);
      await ctx.settle(const Duration(seconds: 6));
      await ctx.finish();
    });

    testWidgets('only tells about it to those who may not record', (tester) async {
      final ctx = await newServer(tester, canRecord: false).open(tab: LiveTvTab.series);

      await ctx.press([select]);

      expect(find.byType(SettingList), findsNothing);
      expect(highlighted(tester), 'Show 2-2');
      await ctx.finish();
    });
  });

  testWidgets('a favourite channel plays from anywhere', (tester) async {
    final server = LiveTvServer(tester);
    server.context.server.answers['GET /Items'] = (ApiRequest request) =>
        newPage([if (request.uri.queryParameters['includeItemTypes'] == 'LiveTvChannel') newChannel(4)]);
    final ctx = await server.open();

    await ctx.press([up, up, up, right, select]);
    expect(card('Channel 4'), findsOneWidget);
    await ctx.press([LogicalKeyboardKey.mediaPlay]);

    expect(ctx.server.to('/Items/c4/PlaybackInfo'), hasLength(1));
    await ctx.finish();
  });
}
