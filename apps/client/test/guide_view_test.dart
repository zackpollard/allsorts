import 'dart:math';

import 'package:client/components/button_row.dart';
import 'package:client/components/channel_logo.dart';
import 'package:client/components/message_panel.dart';
import 'package:client/constants.dart';
import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/guide_painter.dart';
import 'package:client/screens/live_tv/programme_band.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';

GuideTexts _textsOf(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((widget) => widget.painter)
    .whereType<GuidePainter>()
    .single
    .texts;

void main() {
  testWidgets('opens on what is on now, and tells about it', (tester) async {
    final ctx = await LiveTvServer(tester).open();

    expect(find.text('Show 1-0'), findsOneWidget);
    expect(find.textContaining('Channel 1   '), findsOneWidget);

    await ctx.press([down, right]);
    expect(find.text('Show 2-1'), findsOneWidget);
    await ctx.finish();
  });

  for (final (screen, window) in const [('a TV', null), ('a wide window', Size(3440, 1440))]) {
    testWidgets('a long description has room on $screen, but no more than can be read across', (tester) async {
      final summary = 'A summary that goes on for a while. ' * 30;
      final server = LiveTvServer(
        tester,
        answers: {
          'GET $guidePath/1-0': {'Id': '1-0', 'Overview': summary},
        },
      );
      final ctx = await server.open(window: window);

      final room = tester.getSize(find.byType(ProgrammeBand)).width;
      expect(tester.getSize(find.text(summary)).width, min(room, 780));
      expect(room, window == null ? lessThan(780) : greaterThan(780));
      await ctx.finish();
    });
  }

  for (final (screen, window, halfHours) in const [
    ('a TV', null, 5),
    ('a narrow window', Size(900, 600), 4),
    ('a window', Size(1280, 800), 6),
    ('a wide window', Size(2560, 1440), 8),
  ]) {
    testWidgets('has room for names, and shows as much time as fits on $screen', (tester) async {
      final ctx = await LiveTvServer(tester).open(window: window);
      final grid = tester.widget<CustomPaint>(
        find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GuidePainter),
      );

      expect((grid.painter! as GuidePainter).scene.span, guideStep.inMilliseconds * halfHours);
      await ctx.finish();
    });
  }

  for (final (phone, edges) in const [
    (Size(844, 390), EdgeInsets.only(left: 59, right: 59, bottom: 21)),
    (Size(852, 393), EdgeInsets.only(left: 59, right: 59, bottom: 21)),
    // As much that the row before the last one is under it too.
    (Size(820, 1180), EdgeInsets.only(bottom: 100)),
  ]) {
    testWidgets('goes on under the lower edge of $phone, and its last channel ends above it', (tester) async {
      final ctx = await LiveTvServer(tester, channels: 40).open(tab: LiveTvTab.guide, phone: phone, edges: edges);
      Rect rowOf(int channel) =>
          tester.getRect(find.ancestor(of: find.text('$channel'), matching: find.byType(Container)).first);
      final foot = phone.height - edges.bottom;

      for (var i = 0; i < 39; i++) {
        await ctx.press([down]);
        expect(rowOf(i + 2).bottom, lessThanOrEqualTo(foot), reason: 'channel ${i + 2} is highlighted');
      }
      await ctx.press([for (var i = 0; i < 20; i++) up]);
      // There is no gap at the foot in the middle of the list.
      expect(
        tester.getRect(find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GuidePainter)),
        isA<Rect>().having((place) => place.bottom, 'bottom', phone.height),
      );
      expect(
        rowOf(20 + ((phone.height - rowOf(20).top) / GuideMetrics.rowHeight).ceil() - 1).bottom,
        greaterThanOrEqualTo(phone.height - GuideMetrics.gap),
      );
      await ctx.finish();
    });
  }

  testWidgets('has texts of the size that suits the room, and no larger than its rows can hold', (tester) async {
    final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.guide, window: const Size(1280, 440));
    expect(_textsOf(tester).scaler.scale(16), 15);

    setDevice(tester, textScale: 2);
    await ctx.settle();
    expect(_textsOf(tester).scaler.scale(16), 16 * GuideMetrics.mostGrowth);
    await ctx.finish();
  });

  testWidgets('fits what it shows again when someone chooses another typeface', (tester) async {
    final ctx = await LiveTvServer(tester).open(window: const Size(3840, 2160));
    ctx.services.preferences.zoom.value = 60;
    await ctx.settle();
    GuideTexts texts() => _textsOf(tester);
    final before = texts();
    expect(before.most, greaterThan(GuideTexts.least));

    ctx.session.preferences.typeface.value = Typeface.readable;
    await ctx.settle();
    expect(texts(), isNot(before));
    expect(texts().most, before.most);
    await ctx.finish();
  });

  testWidgets('asks again how far the guide goes when that failed', (tester) async {
    final server = LiveTvServer(tester);
    final answers = server.context.server.answers;
    final info = answers['GET /LiveTv/GuideInfo'];
    answers['GET /LiveTv/GuideInfo'] = 500;
    final ctx = await server.open();
    answers['GET /LiveTv/GuideInfo'] = info;
    final lastDay = describeDay(server.start.add(const Duration(days: 6)), today: server.start);

    await ctx.press([up, select]);
    expect(find.text(t('tomorrow')), findsOneWidget);
    expect(find.text(lastDay), findsNothing);
    await ctx.back();
    await ctx.settle(guideTick);
    await ctx.press([select]);

    expect(find.text(lastDay), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('select watches what is on now', (tester) async {
    final ctx = await LiveTvServer(tester).open();

    await ctx.press([down, select]);

    expect(ctx.server.to('/Items/c2/PlaybackInfo'), hasLength(1));
    expect(ctx.platform.player.sessions, hasLength(1));
    await ctx.finish();
  });

  testWidgets('select tells about what comes later', (tester) async {
    final ctx = await LiveTvServer(tester).open();

    await ctx.press([right, select]);

    expect(find.text('Show 1-1'), findsOneWidget);
    expect(find.text(t('record')), findsOneWidget);
    expect(ctx.platform.player.sessions, isEmpty);

    await ctx.back();
    expect(find.text(t('programmes')), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('someone who may not watch gets to read about it', (tester) async {
    final server = LiveTvServer(
      tester,
      answers: const {
        'GET /Users/Me': {
          'Id': 'u1',
          'Policy': {'EnableLiveTvAccess': true, 'EnableMediaPlayback': false},
        },
      },
    );
    final ctx = await server.open();

    await ctx.press([select]);

    expect(ctx.platform.player.sessions, isEmpty);
    expect(find.text('Show 1-0'), findsOneWidget);
    expect(find.text(t('watch')), findsNothing);
    await ctx.finish();
  });

  testWidgets('holding select offers recording', (tester) async {
    final server = LiveTvServer(tester);
    final ctx = await server.open();

    await ctx.press([right]);
    await ctx.hold(select);
    await ctx.press([select]);

    expect(server.bodies('POST', timersPath), [
      {'ProgramId': '1-1', 'PrePaddingSeconds': 60},
    ]);
    expect(find.text(t('recording_planned')), findsOneWidget);
    await ctx.settle(const Duration(seconds: 6));
    await ctx.finish();
  });

  testWidgets('does not offer recording to those who may not', (tester) async {
    final ctx = await LiveTvServer(tester, canRecord: false).open();

    await ctx.press([right]);
    await ctx.hold(select);

    expect(find.text(t('open_details')), findsOneWidget);
    expect(find.text(t('record')), findsNothing);
    await ctx.finish();
  });

  testWidgets('shows a recording that someone else planned', (tester) async {
    final server = LiveTvServer(tester);
    final ctx = await server.open();
    expect(find.textContaining(t('recording_now')), findsNothing);

    server.changed['1-0'] = {'TimerId': 't1', 'Status': 'InProgress'};
    await server.say(SessionMessageType.timerCreated);

    expect(find.textContaining(t('recording_now')), findsOneWidget);
    await ctx.finish();
  });

  group('typing a number', () {
    testWidgets('shows the channel, and goes there after a moment', (tester) async {
      final ctx = await LiveTvServer(tester, channels: 200).open();

      await ctx.press(digits('15'));
      expect(find.text('15'), findsOneWidget);
      expect(find.text('Channel 15'), findsOneWidget);

      await ctx.settle(const Duration(seconds: 3));
      expect(find.text('Show 15-0'), findsOneWidget);
      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });

    testWidgets('works from the buttons above as well', (tester) async {
      final ctx = await LiveTvServer(tester, channels: 200).open();
      await ctx.press([up]);

      await ctx.press(digits('15'));
      await ctx.settle(const Duration(seconds: 3));
      expect(find.text('Show 15-0'), findsOneWidget);

      await ctx.press([down]);
      expect(find.text('Show 16-0'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('back forgets it', (tester) async {
      final ctx = await LiveTvServer(tester, channels: 200).open();

      await ctx.press(digits('15'));
      await ctx.back();
      await ctx.settle(const Duration(seconds: 3));

      expect(find.text('Show 1-0'), findsOneWidget);
      await ctx.press([down]);
      expect(find.text('Show 2-0'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says when nothing has it', (tester) async {
      final ctx = await LiveTvServer(tester, channels: 200).open();

      await ctx.press(digits('201'));
      expect(find.text(t('channel_number_unknown')), findsOneWidget);

      await ctx.settle(const Duration(seconds: 3));
      expect(find.text(t('channel_number_unknown')), findsNothing);
      expect(find.text('Show 1-0'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('can start on another number right after one', (tester) async {
      final ctx = await LiveTvServer(tester).open();

      await ctx.press(digits('91'));
      await ctx.settle(const Duration(seconds: 3));
      expect(find.text('Show 1-0'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('works with arrows alone', (tester) async {
      final ctx = await LiveTvServer(tester).open();

      // Today, all channels, number.
      await ctx.press([up, right, right, select]);
      expect(find.text(t('channel_number_type')), findsOneWidget);

      await ctx.press([right, right, select]);
      await ctx.settle(const Duration(seconds: 3));

      expect(find.text('Show 3-0'), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('says so when there are no channels, and lets the remote out', (tester) async {
    final ctx = await LiveTvServer(tester, channels: 0, answers: {'GET $guidePath': newPage(const [])}).open();
    expect(find.byType(MessagePanel), findsOneWidget);
    expect(find.text(t('channels_none')), findsOneWidget);

    await ctx.press([up, up, right, down]);

    expect(find.text(t('programmes_empty')), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('can try again when the server did not answer', (tester) async {
    final server = LiveTvServer(tester);
    final channels = server.context.server.answers['GET /LiveTv/Channels'];
    server.context.server.answers['GET /LiveTv/Channels'] = const ServerUnreachable('');
    final ctx = await server.open();
    expect(find.text(t('try_again')), findsOneWidget);

    ctx.server.answers['GET /LiveTv/Channels'] = channels;
    await ctx.press([select]);
    await ctx.settle();

    expect(find.text('Show 1-0'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('goes to another day, and back to now', (tester) async {
    final ctx = await LiveTvServer(tester).open();

    await ctx.press([up, select]);
    await ctx.press([down, select]);
    expect(find.text(t('tomorrow')), findsWidgets);

    await ctx.press([up, right, select]);
    await ctx.settle();
    expect(find.text('Show 1-0'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a step builds the two channels it is between, and no button', (tester) async {
    final ctx = await LiveTvServer(tester).open();
    await ctx.press([down]);

    expect(await countBuilt<ChannelLogo>(() => ctx.press([down])), 2);
    expect(await countBuilt<ButtonRow>(() => ctx.press([down])), 0);
    await ctx.finish();
  });

  testWidgets('the dot of one that starts just before the edge stays off the one before it', (tester) async {
    final server = LiveTvServer(tester);
    final edge = server.start.toUtc().add(guideSpan);
    for (final channel in [2, 3]) {
      final starts = '${edge.subtract(const Duration(minutes: 1))}';
      server.changed['$channel-2'] = {'EndDate': starts};
      server.changed['$channel-3'] = {
        'StartDate': starts,
        if (channel == 2) ...{'TimerId': 't', 'SeriesTimerId': 's'},
      };
    }
    final ctx = await server.open();

    final grid = tester.getRect(
      find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GuidePainter),
    );
    Future<Color> endOf(int channel) {
      final top = grid.top + (channel - 1) * GuideMetrics.rowHeight;
      final right = grid.right - grid.width / guideSpan.inMinutes;
      return ctx.brightestIn(Rect.fromLTRB(right - 20, top, right, top + GuideMetrics.rowHeight));
    }

    expect(await endOf(2), await endOf(3));
    await ctx.finish();
  });

  testWidgets('the dot of one that goes on past the edge stands beside its name', (tester) async {
    final server = LiveTvServer(tester);
    final starts = '${server.start.toUtc().add(guideSpan - const Duration(minutes: 20))}';
    for (final (channel, name) in [(2, 'A'), (3, 'A name that is longer than what is in sight')]) {
      server.changed['$channel-2'] = {'EndDate': starts};
      server.changed['$channel-3'] = {'StartDate': starts, 'Name': name, 'TimerId': 't'};
    }
    final ctx = await server.open();

    final grid = tester.getRect(
      find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GuidePainter),
    );
    Future<Color> dotOf(int channel) {
      final top = grid.top + (channel - 1) * GuideMetrics.rowHeight;
      return ctx.brightestIn(Rect.fromLTRB(grid.right - 24, top + 10, grid.right - 8, top + 24));
    }

    expect(await dotOf(3), await dotOf(2));
    await ctx.finish();
  });

  testWidgets('the channel keys turn the page', (tester) async {
    final ctx = await LiveTvServer(tester, channels: 200).open();

    await ctx.press([LogicalKeyboardKey.channelDown]);

    expect(find.text('Show 1-0'), findsNothing);
    expect(find.textContaining(RegExp(r'^Show \d+-0$')), findsOneWidget);
    await ctx.finish();
  });
}
