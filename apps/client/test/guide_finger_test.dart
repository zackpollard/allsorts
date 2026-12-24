import 'package:client/components/channel_logo.dart';
import 'package:client/screens/live_tv/guide_mouse.dart';
import 'package:client/screens/live_tv/guide_painter.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';

const _phone = Size(390, 844);
const _lying = Size(844, 390);
const _tablet = Size(820, 1180);

final _grid = find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GuidePainter);

GuideScene _sceneOf(WidgetTester tester) => (tester.widget<CustomPaint>(_grid).painter! as GuidePainter).scene;

/// With a finger as what was used last.
Future<TestContext> _open(LiveTvServer server, {Size phone = _phone}) async {
  final ctx = await server.open(phone: phone);
  ctx.services.hands!.useFinger();
  await ctx.settle();
  return ctx;
}

void main() {
  for (final (screen, halfHour, channel) in const [(_phone, 128, 76), (_lying, 140, 76), (_tablet, 150, 190)]) {
    testWidgets('half an hour is as wide as a name needs on $screen, and the channels leave it room', (tester) async {
      final ctx = await _open(LiveTvServer(tester), phone: screen);
      final width = tester.getSize(_grid).width;

      expect(_sceneOf(tester).span, closeTo(width / halfHour * guideStep.inMilliseconds, 1));
      final row = find.ancestor(of: find.text('1'), matching: find.byType(Container)).first;
      expect(tester.getSize(row).width, channel - GuideMetrics.gap);
      expect(find.byType(GuideArrow), findsNothing);
      await ctx.finish();
    });
  }

  testWidgets('the number stands below the logo where there is little room, also at a desk', (tester) async {
    final ctx = await LiveTvServer(tester).open(window: const Size(480, 700));
    final logo = tester.getRect(find.byType(ChannelLogo).first);
    final number = tester.getRect(find.text('1'));

    expect(number.top, greaterThanOrEqualTo(logo.bottom));
    expect(number.center.dx, closeTo(logo.center.dx, 1));
    // A mouse has its arrows.
    expect(find.byType(GuideArrow), findsNWidgets(2));
    await ctx.finish();
  });
}
