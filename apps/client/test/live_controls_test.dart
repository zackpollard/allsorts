import 'dart:async';

import 'package:client/components/button_row.dart';
import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/live_controls.dart';
import 'package:client/screens/player/timeline.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';

const channelUp = LogicalKeyboardKey.channelUp;
const channelDown = LogicalKeyboardKey.channelDown;

void main() {
  /// Watches a channel from the guide, and waits until only the picture is left.
  Future<TestContext> watch(LiveTvServer server, {int channel = 1}) async {
    final ctx = await server.open();
    await ctx.press([for (var i = 1; i < channel; i++) down, select]);
    if (server.changed.containsKey('$channel-0')) {
      // It is being recorded, so there is a question first.
      await ctx.press([select]);
    }
    await ctx.settle(controlsTimeout * 1.5);
    expect(find.byType(LiveControls), findsNothing);
    return ctx;
  }

  int opened(TestContext ctx, int channel) => ctx.server.to('/Items/c$channel/PlaybackInfo').length;

  testWidgets('select tells what is on and what comes next, and does not pause', (tester) async {
    final ctx = await watch(LiveTvServer(tester));

    await ctx.press([select]);

    expect(find.text('1   Channel 1'), findsOneWidget);
    expect(find.text('Show 1-0'), findsOneWidget);
    expect(find.textContaining('Show 1-1'), findsOneWidget);
    expect(ctx.platform.player.sessions.single.log, isNot(contains('pause')));
    await ctx.finish();
  });

  testWidgets('the buttons begin at the edge also without a programme or a line', (tester) async {
    final nothing = newPage(const []);
    final ctx = await watch(LiveTvServer(tester, answers: {'GET $guidePath': nothing, 'POST $guidePath': nothing}));

    await ctx.press([select]);

    expect(find.byType(TimelineTrack), findsNothing);
    expect(tester.getRect(find.byType(ButtonRow)).left, tester.getRect(find.text('1   Channel 1')).left);
    await ctx.finish();
  });

  testWidgets('the line of the programme goes by the clock of the server', (tester) async {
    final server = LiveTvServer(tester, ahead: const Duration(hours: 1));
    server.context.platform.relay = FakeRelay();
    final ctx = await watch(server);

    await ctx.press([select]);

    expect(find.text('Show 1-0'), findsOneWidget);
    final track = tester.widget<TimelineTrack>(find.byType(TimelineTrack));
    // It began ten minutes ago, and the picture is at the first of the two minutes that have come in.
    expect(track.span.shareOf(track.position), closeTo(8 / 60, 0.01));
    await ctx.finish();
  });

  testWidgets('the times beside the line stay in one line with every clock', (tester) async {
    final server = LiveTvServer(tester, ahead: const Duration(hours: 10, minutes: 30));
    server.context.platform.relay = FakeRelay();
    final ctx = await watch(server);
    await ctx.press([select]);
    final height = tester.getSize(find.text('10:20')).height;
    final line = tester.getRect(find.byType(TimelineTrack));

    addTearDown(loadStrings);
    ctx.session.preferences.reading.clock.value = ClockFormat.hours12;
    await ctx.settle();

    expect(tester.getSize(find.text('10:20 am')).height, height);
    expect(tester.getRect(find.byType(TimelineTrack)), line);
    await ctx.finish();
  });

  group('the server hears that nobody watches before the line to it goes away', () {
    Future<void> hide(TestContext ctx) async => hideApp(ctx.tester);
    for (final (name, leave, canClose) in [
      ('when the app goes out of sight', hide, true),
      ('when the app goes out of sight and the player does not let go', hide, false),
      ('when somebody else is next', (TestContext ctx) => ctx.services.accounts.activate(null), true),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await watch(LiveTvServer(tester));
        ctx.platform.player.sessions.last.canClose = canClose;
        final last = ctx.server.answers['POST /Sessions/Playing/Stopped'] = Completer<Object?>();

        await leave(ctx);
        await tester.pump();
        expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
        expect(ctx.socket.isOpen, isTrue);

        last.complete(null);
        await tester.pump();
        expect(ctx.socket.isOpen, isFalse);
        showApp(tester);
        await ctx.finish();
      });
    }

    for (final (name, isAnswered) in [
      ('when someone closes the app right after', true),
      ('when someone closes the app and the server never answers', false),
    ]) {
      testWidgets(name, (tester) async {
        final ctx = await watch(LiveTvServer(tester));
        final last = ctx.server.answers['POST /Sessions/Playing/Stopped'] = Completer<Object?>();
        while (find.text('Close Everyfin?').evaluate().isEmpty) {
          await ctx.back();
        }

        await ctx.press([select]);
        expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
        expect(ctx.platform.exits, 0);

        isAnswered ? last.complete(null) : await ctx.settle(lastReportLimit);
        await tester.pump();
        expect(ctx.platform.exits, 1);
        await ctx.finish();
      });
    }

    testWidgets('unless somebody is back by then', (tester) async {
      final ctx = await watch(LiveTvServer(tester));
      final last = ctx.server.answers['POST /Sessions/Playing/Stopped'] = Completer<Object?>();

      hideApp(tester);
      await tester.pump();
      showApp(tester);
      last.complete(null);
      await ctx.settle();

      expect(ctx.socket.isOpen, isTrue);
      await ctx.finish();
    });

    testWidgets('and not for ever', (tester) async {
      final ctx = await watch(LiveTvServer(tester));
      ctx.server.answers['POST /Sessions/Playing/Stopped'] = Completer<Object?>();

      hideApp(tester);
      await ctx.settle(lastReportLimit * 2);

      expect(ctx.socket.isOpen, isFalse);
      showApp(tester);
      await ctx.finish();
    });
  });

  testWidgets('goes on to the next programme by itself', (tester) async {
    final ctx = await watch(LiveTvServer(tester));
    const step = Duration(seconds: 5);
    for (var played = Duration.zero; played < const Duration(minutes: 51); played += step) {
      ctx.platform.player.sessions.single.position = played;
      await tester.pump(step);
    }

    await ctx.press([select]);

    expect(find.text('Show 1-1'), findsOneWidget);
    expect(find.textContaining('Show 1-2'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the channel keys show the next channel at once, and open the last of several', (tester) async {
    final ctx = await watch(LiveTvServer(tester));

    await tester.sendKeyEvent(channelUp);
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(channelUp);
    await tester.pump();
    await tester.pump();
    expect(find.text('3   Channel 3'), findsOneWidget);
    expect((opened(ctx, 2), opened(ctx, 3)), (0, 0));
    await ctx.settle();
    expect((opened(ctx, 2), opened(ctx, 3)), (0, 1));

    await ctx.press([channelDown]);
    expect(opened(ctx, 2), 1);
    await ctx.finish();
  });

  testWidgets('up and down show the other channels, starting at this one', (tester) async {
    final ctx = await watch(LiveTvServer(tester), channel: 3);

    await ctx.press([down]);
    expect(highlighted(tester), 'Channel 3');
    await ctx.back();
    expect(highlighted(tester), isNull);

    await ctx.press([up]);
    await ctx.press([down, select]);
    expect(opened(ctx, 4), 1);
    expect(highlighted(tester), isNull);
    await ctx.finish();
  });

  testWidgets('a number on the remote goes to that channel', (tester) async {
    final ctx = await watch(LiveTvServer(tester), channel: 3);

    await ctx.press(digits('1'));
    expect(find.text('Channel 1'), findsOneWidget);
    expect(opened(ctx, 1), 0);
    await ctx.settle(const Duration(seconds: 3));

    expect(opened(ctx, 1), 1);
    expect(find.text('1   Channel 1'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a click chooses among channels with the same number', (tester) async {
    final channels = newPage([
      newChannel(1),
      newChannel(7),
      newChannel(8, extra: const {'ChannelNumber': '7'}),
    ]);
    final ctx = await watch(LiveTvServer(tester, answers: {'GET /LiveTv/Channels': channels}));

    await ctx.press(digits('7'));
    await tester.tap(find.text('Channel 8'));
    await ctx.settle();

    expect((opened(ctx, 7), opened(ctx, 8)), (0, 1));
    await ctx.finish();
  });

  testWidgets('a number can be typed with arrows alone', (tester) async {
    final ctx = await watch(LiveTvServer(tester));

    await ctx.press([select]);
    await ctx.press([right, select]);
    // To the 5, and to the button below the 9.
    await ctx.press([down, right, select]);
    await ctx.settle(const Duration(seconds: 3));

    expect(opened(ctx, 5), 1);
    await ctx.finish();
  });

  testWidgets('a button leads back to the last channel, and forth', (tester) async {
    final ctx = await watch(LiveTvServer(tester));
    await ctx.press([channelUp]);

    await ctx.press([right, right, select]);
    expect(opened(ctx, 1), 2);
    expect(find.text('Channel 2'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('records what is on', (tester) async {
    final server = LiveTvServer(tester);
    final ctx = await watch(server);

    await ctx.press([select]);
    await ctx.press([right, right, select]);

    expect(server.bodies('POST', timersPath), hasLength(1));
    await ctx.settle(const Duration(seconds: 6));
    await ctx.finish();
  });

  testWidgets('asks before it stops a recording', (tester) async {
    final server = LiveTvServer(tester)..record();
    final ctx = await watch(server, channel: 2);

    await ctx.press([select]);
    await ctx.press([right, right, right, select]);
    expect(find.text(t('recording_stop_question')), findsOneWidget);

    await ctx.press([right, select]);
    expect(server.bodies('DELETE', '$timersPath/t2-0'), hasLength(1));
    await ctx.settle(const Duration(seconds: 6));
    await ctx.finish();
  });

  testWidgets('what is being recorded can be watched from its start', (tester) async {
    final ctx = await watch(LiveTvServer(tester)..record(), channel: 2);

    await ctx.press([select]);
    await ctx.press([right, right, select]);

    expect(ctx.server.to('/Items/r1/PlaybackInfo'), hasLength(1));
    expect(find.byType(LiveControls), findsNothing);
    await ctx.finish();
  });

  testWidgets('someone who may not record is not offered it', (tester) async {
    final ctx = await watch(LiveTvServer(tester, canRecord: false));

    await ctx.press([select]);

    expect(find.text(t('guide')), findsOneWidget);
    expect(find.text(t('record')), findsNothing);
    await ctx.finish();
  });

  group('the guide over the video', () {
    Future<TestContext> openGuide(WidgetTester tester) async {
      final ctx = await watch(LiveTvServer(tester));
      await ctx.press([select]);
      await ctx.press([right, right, right, select]);
      expect(find.text(t('channels_all')), findsOneWidget);
      return ctx;
    }

    testWidgets('goes away when a channel is chosen in it', (tester) async {
      final ctx = await openGuide(tester);

      await ctx.press([down, select]);

      expect(opened(ctx, 2), 1);
      expect(find.text(t('channels_all')), findsNothing);
      await ctx.finish();
    });

    testWidgets('begins below what the device has at the top', (tester) async {
      final ctx = await openGuide(tester);
      final before = tester.getRect(find.text(t('channels_all'))).top;

      setDevice(tester, edges: const EdgeInsets.only(top: 100));
      await ctx.settle();

      expect(tester.getRect(find.text(t('channels_all'))).top, before + 100);
      await ctx.finish();
    });

    testWidgets('goes away when it is the channel that is on already', (tester) async {
      final ctx = await openGuide(tester);

      await ctx.press([select]);

      expect(opened(ctx, 1), 1);
      expect(find.text(t('channels_all')), findsNothing);
      await ctx.finish();
    });

    testWidgets('goes away with the video, and nothing else does', (tester) async {
      final ctx = await openGuide(tester);

      await ctx.session.player.stop();
      await ctx.settle();

      expect(find.text(t('programmes')), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('leaves the channel on when someone goes back', (tester) async {
      final ctx = await openGuide(tester);

      await ctx.back();

      expect(find.text(t('channels_all')), findsNothing);
      expect(ctx.session.watch.channel.value?.id, 'c1');
      expect(ctx.platform.player.sessions.single.log, isNot(contains('close')));
      await ctx.finish();
    });
  });

  testWidgets('a channel that does not open does not keep anyone from the others', (tester) async {
    final server = LiveTvServer(tester, answers: const {'POST /Items/c2/PlaybackInfo': 500});
    final ctx = await watch(server);

    await ctx.press([channelUp]);
    await ctx.settle(const Duration(seconds: 5));
    await ctx.shoot('live-failed');
    expect(find.text(t('try_again')), findsOneWidget);
    expect(find.text('2   Channel 2'), findsOneWidget);

    await tester.sendKeyEvent(channelUp);
    await tester.pump();
    await tester.pump();
    expect(find.text('3   Channel 3'), findsOneWidget);
    expect(find.text(t('try_again')), findsNothing);
    await ctx.settle();
    expect(opened(ctx, 3), 1);
    expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.playing);
    await ctx.finish();
  });

  testWidgets('the channels opened over one that failed stay until something is chosen', (tester) async {
    final server = LiveTvServer(tester, answers: const {'POST /Items/c2/PlaybackInfo': 500});
    final ctx = await watch(server);
    await ctx.press([channelUp]);
    await ctx.settle(const Duration(seconds: 5));
    expect(find.text(t('try_again')), findsOneWidget);

    await ctx.press([down]);
    expect(highlighted(tester), 'Channel 2');
    ctx.session.player.queue.setRepeat(RepeatMode.repeatAll);
    await ctx.settle();

    expect(highlighted(tester), 'Channel 2');
    await ctx.finish();
  });
}
