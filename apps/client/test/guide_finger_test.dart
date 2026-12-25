import 'package:client/components/channel_logo.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/places_bar.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/screens/live_tv/guide_mouse.dart';
import 'package:client/screens/live_tv/guide_painter.dart';
import 'package:client/screens/live_tv/live_shelves.dart';
import 'package:client/screens/live_tv/programme_band.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'guide_place.dart';
import 'harness.dart';
import 'live_tv_server.dart';
import 'test_mouse.dart';

const _phone = Size(390, 844);
const _lying = Size(844, 390);
const _tablet = Size(820, 1180);

/// Longer than any of them goes on.
const _throw = Duration(seconds: 3);

/// With a finger as what was used last.
Future<TestContext> _open(LiveTvServer server, {Size phone = _phone}) async {
  final ctx = await server.open(tab: LiveTvTab.guide, phone: phone);
  ctx.services.hands!.useFinger();
  await ctx.settle();
  return ctx;
}

void main() {
  for (final (screen, halfHour, channel) in const [(_phone, 128, 76), (_lying, 140, 76), (_tablet, 150, 190)]) {
    testWidgets('half an hour is as wide as a name needs on $screen, and the channels leave it room', (tester) async {
      final ctx = await _open(LiveTvServer(tester), phone: screen);
      final width = GuideOnScreen(tester).place.width;

      expect(GuideOnScreen(tester).painter.scene.span, closeTo(width / halfHour * guideStep.inMilliseconds, 1));
      final row = find.ancestor(of: find.text('1'), matching: find.byType(Container)).first;
      expect(tester.getSize(row).width, channel - GuideMetrics.gap);
      expect(find.byType(GuideArrow), findsNothing);
      await ctx.finish();
    });
  }

  testWidgets('the number stands below the logo where there is little room, also at a desk', (tester) async {
    final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.guide, window: const Size(480, 700));
    final logo = tester.getRect(find.byType(ChannelLogo).first);
    final number = tester.getRect(find.text('1'));

    expect(number.top, greaterThanOrEqualTo(logo.bottom));
    expect(number.center.dx, closeTo(logo.center.dx, 1));
    // A mouse has its arrows.
    expect(find.byType(GuideArrow), findsNWidgets(2));
    await ctx.finish();
  });

  testWidgets('pressing its place in the bar again leads to now and the first channel, and then loads it anew', (
    tester,
  ) async {
    final server = LiveTvServer(tester, channels: 40);
    final ctx = await _open(server);
    final guide = GuideOnScreen(tester);
    final start = guide.view;
    final place = find.descendant(of: find.byType(PlacesBar), matching: find.text('Live TV'));
    Future<List<String>> pressAgain() async {
      ctx.server.requests.clear();
      await ctx.fingers.tap(tester.getCenter(place));
      await ctx.settle();
      return [for (final request in ctx.server.requests) '${request.method} ${request.uri.path}'];
    }

    final middle = guide.place.center;
    await ctx.fingers.pull(middle, middle - const Offset(0, 260));
    await ctx.fingers.pull(middle, middle - const Offset(260, 0));
    await ctx.settle();
    expect(guide.view.row, greaterThan(start.row));
    expect(guide.view.time, greaterThan(start.time));

    expect(await pressAgain(), isNot(contains('GET /LiveTv/Channels')));
    expect(guide.view, (row: 0, time: start.time));

    ctx.server.answers['GET /LiveTv/Channels'] = newPage([newChannel(7)]);
    expect(await pressAgain(), containsAll(['GET /LiveTv/Channels', 'POST $guidePath']));
    expect(find.text('7'), findsOneWidget);
    expect(find.text('1'), findsNothing);

    ctx.server.answers['GET /LiveTv/Channels'] = const ServerUnreachable('');
    await pressAgain();
    expect(find.text('7'), findsOneWidget);
    expect(find.text("Can't reach your server"), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a small guide says the day above its channels once it begins on another one', (tester) async {
    // Half past four on a Saturday.
    final now = testNow(tester);
    final ahead = DateTime(now.year, now.month, now.day + DateTime.saturday - now.weekday, 16, 30).difference(now);
    final ctx = await _open(LiveTvServer(tester, ahead: ahead));
    for (final (day, word) in [(1, 'Tomorrow'), (2, 'Monday')]) {
      await ctx.fingers.tap(tester.getCenter(find.byIcon(AppIcons.date)));
      await ctx.settle();
      final days = tester.widget<OptionList<DateTime>>(find.byType(OptionList<DateTime>)).options;
      final chosen = days[days.indexWhere((option) => option.label == t('tomorrow')) + day - 1];
      await ctx.fingers.tap(tester.getCenter(find.text(chosen.label)));
      await ctx.settle();

      final corner = GuideOnScreen(tester).place.topLeft;
      final said = tester.getRect(find.text(word));
      expect((said.right <= corner.dx, said.bottom <= corner.dy), (true, true));
    }
    await ctx.finish();
  });

  testWidgets('a guide that lies on its side has five channels, with the tabs and its tools in one line', (
    tester,
  ) async {
    final ctx = await _open(LiveTvServer(tester), phone: _lying);
    final tabs = find.text(t('channels'));

    expect(tester.getCenter(find.byIcon(AppIcons.number)).dy, tester.getCenter(tabs).dy);
    expect(GuideOnScreen(tester).place.height / GuideMetrics.rowHeight, greaterThan(5));
    expectTargets(tester);
    await ctx.fingers.tap(tester.getCenter(find.text(t('programmes'))));
    await ctx.settle();
    // What has no tools has the tabs in a line of their own, and they go back from there.
    expect(find.byType(LiveShelves), findsOneWidget);
    await ctx.fingers.tap(tester.getCenter(find.text(t('guide'))));
    await ctx.settle();
    expect(GuideOnScreen.finder, findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a tablet has the channels where a TV says what the highlight is on', (tester) async {
    final ctx = await _open(LiveTvServer(tester), phone: const Size(1180, 820));

    expect(find.byType(ProgrammeBand), findsNothing);
    expect(find.text(t('today')), findsOneWidget);
    await ctx.finish();
  });

  group('when the phone is turned', () {
    Future<void> turn(TestContext ctx, Size phone) async {
      ctx.tester.view.physicalSize = phone * ctx.tester.view.devicePixelRatio;
      await ctx.settle();
    }

    testWidgets('the guide begins at the same time and channel, wherever a finger has been', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200), phone: _lying);
      await ctx.fingers.pull(const Offset(780, 350), const Offset(780, 200));
      await ctx.settle();
      final before = GuideOnScreen(tester).view;
      expect(before.row, greaterThan(0));

      await turn(ctx, _phone);
      expect(GuideOnScreen(tester).view, before);
      await ctx.finish();
    });

    testWidgets('it keeps the first channel when the finger was on one that has no room any more', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));
      await ctx.fingers.pull(const Offset(120, 400), const Offset(120, 300));
      await ctx.settle();
      final before = GuideOnScreen(tester).view;
      await ctx.fingers.tap(Offset(200, GuideOnScreen(tester).place.top + 9.5 * GuideMetrics.rowHeight));
      await ctx.settle();
      await ctx.back();

      await turn(ctx, _lying);
      expect(GuideOnScreen(tester).view, before);
      await turn(ctx, _phone);
      expect(GuideOnScreen(tester).view, before);
      await ctx.finish();
    });
  });

  group('a pull', () {
    testWidgets('through time stays on its channels, however crooked it is', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));
      final before = GuideOnScreen(tester).view;

      await ctx.fingers.pull(
        const Offset(320, 400),
        const Offset(120, 300),
        meanwhile: () async {
          expect(GuideOnScreen(tester).view.row, before.row);
          expect(GuideOnScreen(tester).view.time, greaterThan(before.time));
        },
      );
      await ctx.settle();
      expect(GuideOnScreen(tester).view.row, before.row);
      expect(GuideOnScreen(tester).isAtMark, isTrue);
      await ctx.finish();
    });

    testWidgets('through the channels stays at its time', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));
      final before = GuideOnScreen(tester).view;

      await ctx.fingers.pull(
        const Offset(300, 700),
        const Offset(220, 400),
        meanwhile: () async {
          expect(GuideOnScreen(tester).view.time, before.time);
          expect(GuideOnScreen(tester).view.row, greaterThan(before.row));
        },
      );
      await ctx.settle();
      expect(GuideOnScreen(tester).view.time, before.time);
      expect(GuideOnScreen(tester).isAtMark, isTrue);
      await ctx.finish();
    });

    testWidgets('goes nowhere with a single channel', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 1));
      final before = GuideOnScreen(tester).view;

      await ctx.fingers.throwAcross(const Offset(300, 700), const Offset(300, 400));
      await ctx.settle();
      expect(GuideOnScreen(tester).view, before);
      await ctx.finish();
    });
  });

  group('a throw', () {
    testWidgets('goes on through the channels, and ends at one', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));

      await ctx.fingers.throwAcross(const Offset(300, 700), const Offset(300, 500));
      final let = GuideOnScreen(tester).view;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final (:row, time: _) = GuideOnScreen(tester).view;
      expect(row, greaterThan(let.row));
      await ctx.settle(_throw);
      expect(GuideOnScreen(tester).view.row, greaterThan(row + 5));
      expect(GuideOnScreen(tester).view.time, let.time);
      expect(GuideOnScreen(tester).isAtMark, isTrue);
      await ctx.finish();
    });

    testWidgets('goes on through time, and ends at a mark', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));

      await ctx.fingers.throwAcross(const Offset(350, 500), const Offset(250, 500));
      final let = GuideOnScreen(tester).view;
      await ctx.settle(_throw);
      expect(GuideOnScreen(tester).view.time, greaterThan(let.time + guideStep.inMilliseconds));
      expect(GuideOnScreen(tester).view.row, let.row);
      expect(GuideOnScreen(tester).isAtMark, isTrue);
      await ctx.finish();
    });

    testWidgets('stops at the last channel', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 30));

      await ctx.fingers.throwAcross(const Offset(300, 740), const Offset(300, 300));
      await ctx.settle(_throw);
      expect(tester.getRect(find.text('30')).bottom, lessThan(tester.getRect(find.byType(PlacesBar)).top));
      final end = GuideOnScreen(tester).view;
      await ctx.fingers.throwAcross(const Offset(300, 740), const Offset(300, 300));
      await ctx.settle(_throw);
      expect(GuideOnScreen(tester).view, end);
      await ctx.finish();
    });

    testWidgets('can be caught, and that opens nothing', (tester) async {
      final ctx = await _open(LiveTvServer(tester, channels: 200));

      await ctx.fingers.throwAcross(const Offset(300, 700), const Offset(300, 500));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final caught = GuideOnScreen(tester).view;
      await ctx.fingers.tap(const Offset(300, 500));
      await ctx.settle(_throw);
      expect(GuideOnScreen(tester).view.row, closeTo(caught.row, 1));
      expect(GuideOnScreen(tester).isAtMark, isTrue);
      expect(GuideOnScreen.finder, findsOneWidget);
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
      final first = GuideOnScreen(tester).view.row;
      await ctx.settle(_throw);
      final last = GuideOnScreen(tester).view.row.toInt() + 1;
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
        final now = testNow(tester);
        final ahead = DateTime(now.year, now.month, now.day, hour, 10).difference(now);
        final ctx = await _open(LiveTvServer(tester, ahead: ahead));

        expect((await read(tester, ctx)).take(hours.length + 3), [t('now'), ...hours, t('midnight'), t('tomorrow')]);
        await ctx.fingers.tap(tester.getCenter(find.text(t('midnight'))));
        await ctx.settle();
        expect(GuideOnScreen(tester).view.time, DateTime(now.year, now.month, now.day + 1).millisecondsSinceEpoch);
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
