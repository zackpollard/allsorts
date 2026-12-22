import 'dart:async';

import 'package:client/i18n.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';

void main() {
  /// Someone pressed Record on `2-0` a moment ago. The server says that it is planned until its tuner is there, and
  /// says nothing when that changes.
  LiveTvServer newServer(WidgetTester tester) {
    final server = LiveTvServer(tester)..record();
    server.changed['2-0'] = {'TimerId': 't2-0', 'Status': 'New'};
    return server;
  }

  group('a recording that has only just begun', () {
    testWidgets('can be watched from its start', (tester) async {
      final ctx = await newServer(tester).open();

      await ctx.press([down, select]);
      expect(find.text(t('recording_running')), findsOneWidget);
      await ctx.press([right, select]);

      expect(ctx.server.to('/Items/r1/PlaybackInfo'), hasLength(1));
      await ctx.finish();
    });

    testWidgets('is only stopped after a question', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open();

      await ctx.press([down]);
      await ctx.hold(select);
      expect(ctx.choices, containsAll([t('watch_from_start'), t('recording_stop')]));
      expect(ctx.choices, isNot(contains(t('recording_cancel'))));
      await ctx.choose(t('recording_stop'));
      expect(find.text(t('recording_stop_question')), findsOneWidget);
      expect(server.bodies('DELETE', '$timersPath/t2-0'), isEmpty);

      await ctx.press([right, select]);
      expect(server.bodies('DELETE', '$timersPath/t2-0'), hasLength(1));
      await ctx.settle(const Duration(seconds: 6));
      await ctx.finish();
    });

    testWidgets('is offered over the video as such', (tester) async {
      final ctx = await newServer(tester).open();
      await ctx.press([down, select]);
      await ctx.press([select]);

      expect(find.text(t('watch_from_start')), findsOneWidget);
      expect(find.text(t('recording_stop')), findsOneWidget);
      await ctx.finish();
    });
  });

  group('from the start', () {
    /// In the guide, with the question of where to start answered. The server answers with [recordings].
    Future<TestContext> choose(LiveTvServer server, Object? recordings) async {
      final ctx = await server.open();
      ctx.server.answers['GET /LiveTv/Recordings'] = recordings;
      await ctx.press([down, select]);
      await ctx.press([right, select]);
      return ctx;
    }

    testWidgets('waits for a recording that the server does not list yet', (tester) async {
      final server = newServer(tester);
      var asked = 0;
      final ctx = await choose(server, (ApiRequest _) => newPage([if (++asked > 1) newRecording(server)]));
      expect(find.text(t('recording_starting')), findsOneWidget);
      await ctx.settle(recordingArrivalInterval);

      expect(ctx.server.to('/Items/r1/PlaybackInfo'), hasLength(1));
      expect(ctx.server.to('/Items/c2/PlaybackInfo'), isEmpty);
      await ctx.settle(const Duration(seconds: 6));
      await ctx.finish();
    });

    testWidgets('says so when there is no way to the beginning', (tester) async {
      final ctx = await choose(newServer(tester), newPage(const []));
      await ctx.settle(recordingArrivalInterval * recordingArrivalTries);

      expect(find.text(t('recording_no_start')), findsOneWidget);
      expect(ctx.server.to('/Items/c2/PlaybackInfo'), hasLength(1));
      await ctx.settle(const Duration(seconds: 6));
      await ctx.finish();
    });

    testWidgets('does not come up over what someone went to meanwhile', (tester) async {
      final server = newServer(tester);
      final held = Completer<Object?>();
      final ctx = await choose(server, held);

      await ctx.press([down, select]);
      expect(ctx.server.to('/Items/c3/PlaybackInfo'), hasLength(1));
      held.complete(newPage([newRecording(server)]));
      await ctx.settle();

      expect(ctx.server.to('/Items/r1/PlaybackInfo'), isEmpty);
      expect(ctx.session.watch.channel.value!.id, 'c3');
      await ctx.finish();
    });

    testWidgets('does not come up after someone has left', (tester) async {
      final server = newServer(tester);
      final held = Completer<Object?>();
      final ctx = await choose(server, held);

      // To the home screen.
      await ctx.press([up, up, up, up, left]);
      held.complete(newPage([newRecording(server)]));
      await ctx.settle();

      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });

    testWidgets('is forgotten once the channel keys are used', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open();
      await ctx.press([down, select]);
      await ctx.press([select]);
      final held = ctx.server.answers['GET /LiveTv/Recordings'] = Completer<Object?>();
      await ctx.press([select]);
      await ctx.press([right, right, select]);

      await ctx.press([LogicalKeyboardKey.channelUp]);
      held.complete(newPage([newRecording(server)]));
      await ctx.settle();

      expect(ctx.server.to('/Items/r1/PlaybackInfo'), isEmpty);
      expect(ctx.session.watch.channel.value!.id, 'c3');
      await ctx.finish();
    });
  });

  testWidgets('a programme shows its channel without asking for it first', (tester) async {
    final server = LiveTvServer(tester, answers: {'GET /LiveTv/Channels/c2': Completer<Object?>()});
    final ctx = await server.open();

    await ctx.press([down, select]);

    expect(ctx.server.to('/Items/c2/PlaybackInfo'), hasLength(1));
    await ctx.finish();
  });

  group('not recording something', () {
    LiveTvServer planned(WidgetTester tester, {required String status}) {
      final server = LiveTvServer(tester);
      server.changed['1-1'] = {'TimerId': 't1-1', 'Status': 'New'};
      server.context.server.answers.addAll({
        'GET $timersPath/t1-1': newTimer(server, '1-1', extra: {'Status': status}),
        'DELETE $timersPath/t1-1': 204,
      });
      return server;
    }

    Future<TestContext> cancel(LiveTvServer server) async {
      final ctx = await server.open();
      await ctx.press([right]);
      await ctx.hold(select);
      await ctx.choose(t('recording_cancel'));
      return ctx;
    }

    testWidgets('needs no question before it begins', (tester) async {
      final server = planned(tester, status: 'New');
      final ctx = await cancel(server);

      expect(server.bodies('DELETE', '$timersPath/t1-1'), hasLength(1));
      await ctx.settle(const Duration(seconds: 6));
      await ctx.finish();
    });

    testWidgets('asks when the recording has begun ahead of the programme', (tester) async {
      final server = planned(tester, status: 'InProgress');
      final ctx = await cancel(server);

      expect(find.text(t('recording_stop_question')), findsOneWidget);
      expect(server.bodies('DELETE', '$timersPath/t1-1'), isEmpty);
      await ctx.finish();
    });

    testWidgets('asks in the options as well', (tester) async {
      final server = planned(tester, status: 'InProgress');
      final ctx = await server.open();
      await ctx.press([right]);
      await ctx.hold(select);
      await ctx.choose(t('recording_options'));
      await ctx.choose(t('recording_cancel'));

      expect(find.text(t('recording_stop_question')), findsOneWidget);
      expect(server.bodies('DELETE', '$timersPath/t1-1'), isEmpty);
      await ctx.finish();
    });
  });
}
