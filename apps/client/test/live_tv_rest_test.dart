import 'package:client/i18n.dart';
import 'package:client/screens/player_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';

const _phone = Size(390, 844);
const _long = Duration(hours: 2);

void main() {
  /// With a recording that is running, and one that is planned.
  LiveTvServer newServer(WidgetTester tester) {
    final server = LiveTvServer(tester, channels: 60)..record();
    server.context.server.answers.addAll({
      'GET $timersPath': newPage([
        newTimer(server, '2-0', extra: {'Status': 'InProgress'}),
      ]),
      'GET $guidePath': newPage([server.newShow(3, 0)]),
    });
    return server;
  }

  for (final tab in LiveTvTab.values) {
    testWidgets('${tab.name} asks for nothing behind another place, and catches up', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open(tab: tab, phone: _phone);
      ctx.services.hands!.useFinger();
      await ctx.settle();
      Future<void> goTo(String place) async {
        await ctx.fingers.tap(tester.getCenter(find.text(place).last));
        await ctx.settle();
      }

      await goTo(t('home'));
      final before = ctx.server.requests.length;
      await server.pass(_long);
      expect(server.askedSince(before), isEmpty);

      await goTo('Live TV');
      expect(server.askedSince(before), isNotEmpty);
      await ctx.finish();
    });
  }

  for (final (name, tab) in [('list of channels', LiveTvTab.channels), ('guide', LiveTvTab.guide)]) {
    testWidgets('the $name asks for nothing under a video, and shows what is on after it', (tester) async {
      final server = newServer(tester);
      final ctx = await server.open(tab: tab);
      await ctx.press([select]);
      await ctx.settle(const Duration(seconds: 3));
      expect(find.byType(PlayerScreen), findsOneWidget);

      final before = ctx.server.requests.length;
      await server.pass(_long);
      expect(server.askedSince(before), isEmpty);

      await ctx.back();
      await ctx.settle();
      expect(server.askedSince(before), isNotEmpty);
      await ctx.finish();
    });
  }
}
