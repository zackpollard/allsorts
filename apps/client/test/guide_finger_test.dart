import 'package:client/components/channel_logo.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/guide_mouse.dart';
import 'package:client/screens/live_tv/guide_painter.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';
import 'test_mouse.dart';

const _phone = Size(390, 844);
const _lying = Size(844, 390);
const _tablet = Size(820, 1180);

final _grid = find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is GuidePainter);

GuidePainter _painterOf(WidgetTester tester) => tester.widget<CustomPaint>(_grid).painter! as GuidePainter;

GuideScene _sceneOf(WidgetTester tester) => _painterOf(tester).scene;

/// The first channel in view and the time at the left, wherever between two of them that is.
GuideWindow _viewOf(WidgetTester tester) => _painterOf(tester).view.at;

bool _isAtMark(GuideWindow view) => view.row % 1 == 0 && view.time % guideStep.inMilliseconds == 0;

/// Longer than any of them goes on.
const _throw = Duration(seconds: 3);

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

  group('a pull', () {
    testWidgets('through time stays on its channels, however crooked it is', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));
      final before = _viewOf(tester);

      await ctx.fingers.pull(
        const Offset(320, 400),
        const Offset(120, 300),
        meanwhile: () async {
          expect(_viewOf(tester).row, before.row);
          expect(_viewOf(tester).time, greaterThan(before.time));
        },
      );
      await ctx.settle();
      expect(_viewOf(tester).row, before.row);
      expect(_isAtMark(_viewOf(tester)), isTrue);
      await ctx.finish();
    });

    testWidgets('through the channels stays at its time', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));
      final before = _viewOf(tester);

      await ctx.fingers.pull(
        const Offset(300, 700),
        const Offset(220, 400),
        meanwhile: () async {
          expect(_viewOf(tester).time, before.time);
          expect(_viewOf(tester).row, greaterThan(before.row));
        },
      );
      await ctx.settle();
      expect(_viewOf(tester).time, before.time);
      expect(_isAtMark(_viewOf(tester)), isTrue);
      await ctx.finish();
    });

    testWidgets('goes nowhere with a single channel', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 1));
      final before = _viewOf(tester);

      await ctx.fingers.throwAcross(const Offset(300, 700), const Offset(300, 400));
      await ctx.settle();
      expect(_viewOf(tester), before);
      await ctx.finish();
    });
  });

  group('a throw', () {
    testWidgets('goes on through the channels, and ends at one', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));

      await ctx.fingers.throwAcross(const Offset(300, 700), const Offset(300, 500));
      final let = _viewOf(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final (:row, time: _) = _viewOf(tester);
      expect(row, greaterThan(let.row));
      await ctx.settle(_throw);
      expect(_viewOf(tester).row, greaterThan(row + 5));
      expect(_viewOf(tester).time, let.time);
      expect(_isAtMark(_viewOf(tester)), isTrue);
      await ctx.finish();
    });

    testWidgets('goes on through time, and ends at a mark', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));

      await ctx.fingers.throwAcross(const Offset(350, 500), const Offset(250, 500));
      final let = _viewOf(tester);
      await ctx.settle(_throw);
      expect(_viewOf(tester).time, greaterThan(let.time + guideStep.inMilliseconds));
      expect(_viewOf(tester).row, let.row);
      expect(_isAtMark(_viewOf(tester)), isTrue);
      await ctx.finish();
    });

    testWidgets('stops at the last channel', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 30));

      await ctx.fingers.throwAcross(const Offset(300, 780), const Offset(300, 300));
      await ctx.settle(_throw);
      expect(tester.getRect(find.text('30')).bottom, lessThan(_phone.height));
      final end = _viewOf(tester);
      await ctx.fingers.throwAcross(const Offset(300, 780), const Offset(300, 300));
      await ctx.settle(_throw);
      expect(_viewOf(tester), end);
      await ctx.finish();
    });

    testWidgets('can be caught, and that opens nothing', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));

      await ctx.fingers.throwAcross(const Offset(300, 700), const Offset(300, 500));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final caught = _viewOf(tester);
      await ctx.fingers.tap(const Offset(300, 500));
      await ctx.settle(_throw);
      expect(_viewOf(tester).row, closeTo(caught.row, 1));
      expect(_isAtMark(_viewOf(tester)), isTrue);
      expect(_grid, findsOneWidget);
      expect(ctx.platform.player.sessions, isEmpty);
      await ctx.finish();
    });

    testWidgets('asks for where it ends while it is on its way', (tester) async {
      final server = LiveTvServer(tester, channels: 200);
      final ctx = await _open(server);
      Iterable<Object?> asked() => [
        for (final body in server.bodies('POST', guidePath))
          ...(body! as Map<String, Object?>)['ChannelIds']! as List<Object?>,
      ];

      await ctx.fingers.throwAcross(const Offset(300, 700), const Offset(300, 500));
      await tester.pump(const Duration(milliseconds: 20));
      final early = asked().toList();
      final first = _viewOf(tester).row;
      await ctx.settle(_throw);
      final last = _viewOf(tester).row.toInt() + 1;
      expect(last, greaterThan(first + 10));
      expect(early, contains('c$last'));
      await ctx.finish();
    });
  });

  group('the button with the day', () {
    /// Opens it at that time of day, and says what is in there.
    Future<List<String>> read(WidgetTester tester, TestContext ctx, {bool isByMouse = false}) async {
      final button = find.text(t('today')).first;
      await (isByMouse ? TestMouse(ctx).click(button) : ctx.fingers.tap(tester.getCenter(button)));
      await ctx.settle();
      return [
        for (final option in tester.widgetList<OptionList<DateTime>>(find.byType(OptionList<DateTime>)).single.options)
          option.label,
      ];
    }

    for (final (hour, hours) in const [
      (9, ['20:00', '22:00']),
      (21, ['22:00']),
      (23, <String>[]),
    ]) {
      testWidgets('has what is left of today at $hour, and the days after it', (tester) async {
        final now = tester.binding.clock.now();
        final ahead = DateTime(now.year, now.month, now.day, hour, 10).difference(now);
        final ctx = await _open(LiveTvServer(tester, ahead: ahead));

        expect((await read(tester, ctx)).take(hours.length + 3), [t('now'), ...hours, t('midnight'), t('tomorrow')]);
        await ctx.fingers.tap(tester.getCenter(find.text(t('midnight'))));
        await ctx.settle();
        expect(_viewOf(tester).time, DateTime(now.year, now.month, now.day + 1).millisecondsSinceEpoch);
        await ctx.finish();
      });
    }

    testWidgets('has the days alone for a mouse that has all the room', (tester) async {
      final ctx = await LiveTvServer(tester).open(window: const Size(1280, 800));

      expect((await read(tester, ctx, isByMouse: true)).take(2), [t('today'), t('tomorrow')]);
      await ctx.finish();
    });
  });
}
