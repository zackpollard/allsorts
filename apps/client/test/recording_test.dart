import 'package:client/i18n.dart';
import 'package:flutter_test/flutter_test.dart';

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
