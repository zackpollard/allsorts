import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/programme_sheet.dart';
import 'package:core/core.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'guide_place.dart';
import 'harness.dart';
import 'live_tv_server.dart';

const _phone = Size(390, 844);

void main() {
  /// Everything that a screen reader finds in there by itself.
  FinderBase<SemanticsNode> spoken(String label) => find.semantics.byLabel(label);

  /// What is on [channel] now, and an hour later.
  String on(int channel) => 'Show $channel-0, Channel $channel, 23:50 – 00:50';

  String next(int channel) => 'Show $channel-1, Channel $channel, 00:50 – 01:50';

  Future<void> read(
    WidgetTester tester,
    LiveTvServer server,
    Future<void> Function(TestContext ctx) act, {
    bool isPhone = true,
  }) async {
    final handle = tester.ensureSemantics();
    final ctx = await server.open(tab: LiveTvTab.guide, phone: isPhone ? _phone : null);
    ctx.services.hands?.useFinger();
    await ctx.settle();
    await act(ctx);
    handle.dispose();
    await ctx.finish();
  }

  testWidgets('each channel and each programme in sight is said by itself, with what a finger does there', (
    tester,
  ) async {
    await read(tester, LiveTvServer(tester)..record(), (ctx) async {
      for (final label in ['2   Channel 2', '${on(2)}, ${t('recording_now')}', on(3), next(3)]) {
        expect(spoken(label), findsOne, reason: label);
        expect(
          spoken(label).evaluate().single,
          isSemantics(isButton: true, hasTapAction: true, hasLongPressAction: true),
          reason: label,
        );
      }
      final box = spoken(on(3)).evaluate().single;
      final place = GuideOnScreen(tester);
      expect(box.rect.top, 2 * 56);
      expect(box.rect.left, 0);
      expect(box.rect.right, lessThan(place.place.width));
    });
  });

  testWidgets('a programme opens its sheet', (tester) async {
    await read(tester, LiveTvServer(tester), (ctx) async {
      tester.semantics.tap(spoken(next(4)));
      await ctx.settle();

      expect(find.descendant(of: find.byType(ProgrammeSheet), matching: find.text('Show 4-1')), findsOneWidget);
    });
  });

  testWidgets('a channel is watched, and has its menu', (tester) async {
    await read(tester, LiveTvServer(tester), (ctx) async {
      tester.semantics.longPress(spoken('3   Channel 3'));
      await ctx.settle();
      expect(find.text(t('channel_programmes')), findsOneWidget);
      await ctx.back();
      await ctx.settle();

      tester.semantics.tap(spoken('3   Channel 3'));
      await ctx.settle();
      expect(ctx.server.to('/Items/c3/PlaybackInfo'), hasLength(1));
    });
  });

  testWidgets('goes on through the channels and through time, and says what is there then', (tester) async {
    await read(tester, LiveTvServer(tester, channels: 60), (ctx) async {
      final guide = GuideOnScreen(tester);
      final before = guide.view;
      final whole = find.semantics.byPredicate((node) => node.getSemanticsData().hasAction(SemanticsAction.scrollUp));

      tester.semantics.scrollUp(scrollable: whole);
      await ctx.settle();
      final row = guide.view.row.toInt();
      expect(row, greaterThan(before.row + 5));
      expect(spoken(on(1)), findsNothing);
      expect(spoken(on(row + 1)), findsOne);

      tester.semantics.scrollLeft(scrollable: whole);
      await ctx.settle();
      expect(guide.view.time, greaterThan(before.time));
      expect(guide.view.row, row);
      expect(spoken(next(row + 1)), findsOne);

      tester.semantics.scrollRight(scrollable: whole);
      tester.semantics.scrollDown(scrollable: whole);
      await ctx.settle();
      expect(guide.view, before);
    });
  });

  testWidgets('what comes on another day says which', (tester) async {
    final now = tester.binding.clock.now();
    final ahead = DateTime(now.year, now.month, now.day, 23, 30).difference(now);
    await read(tester, LiveTvServer(tester, ahead: ahead), (_) async {
      expect(spoken('Show 2-0, Channel 2, 23:20 – 00:20'), findsOne);
      expect(spoken('Show 2-1, Channel 2, ${t('tomorrow')}, 00:20 – 01:20'), findsOne);
    });
  });

  testWidgets('a channel without a guide says so', (tester) async {
    final server = LiveTvServer(tester, answers: {'POST $guidePath': newPage(const [])});
    await read(tester, server, (_) async {
      expect(spoken('${t('no_guide')}, Channel 2'), findsAtLeast(1));
    });
  });

  testWidgets('a TV goes by its highlight, as ever', (tester) async {
    await read(tester, LiveTvServer(tester), isPhone: false, (_) async {
      expect(spoken(on(2)), findsNothing);
      expect(find.semantics.byLabel(RegExp(r'Channel 8\nShow 1-0$')), findsOne);
    });
  });
}
