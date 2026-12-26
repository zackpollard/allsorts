import 'package:client/components/item_card.dart';
import 'package:client/i18n.dart';
import 'package:client/icons.dart';
import 'package:client/screens/live_tv/programme_rows.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';
import 'live_tv_server.dart';

const _phone = Size(390, 844);

void main() {
  Future<TestContext> open(LiveTvServer server, {Size phone = _phone, double textScale = 1}) async {
    final ctx = await server.open(tab: LiveTvTab.channels, phone: phone);
    setDevice(ctx.tester, textScale: textScale);
    ctx.services.hands!.useFinger();
    await ctx.settle();
    return ctx;
  }

  double topOf(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

  testWidgets('a channel says what is on, how long it goes on and what comes next', (tester) async {
    final server = LiveTvServer(tester)..record();
    final ctx = await open(server);
    await ctx.shoot('channels_phone');

    expect(topOf(tester, 'Channel 2'), lessThan(topOf(tester, 'Show 2-0')));
    expect(topOf(tester, 'Show 2-0'), lessThan(tester.getTopLeft(find.textContaining('Show 2-1')).dy));
    expect(find.text(t('time_left', {'time': '49m'})), findsWidgets);
    expect(find.byType(PlanMark), findsOneWidget);
    // As long as what is on, however little of that is over.
    expect(tester.getSize(find.byType(ProgressLine).first).width, greaterThan(200));
    expectTargets(tester);
    await ctx.finish();
  });

  for (final (name, phone, textScale) in [
    ('on a small phone', const Size(360, 640), 1.0),
    ('on a phone that lies on its side', const Size(844, 390), 1.0),
    ('on a tablet', const Size(820, 1180), 1.0),
    ('in large texts', _phone, 1.3),
    ('in very large texts', _phone, 2.0),
    ('in the smallest window', const Size(320, 320), 1.0),
  ]) {
    testWidgets('all of it has room $name', (tester) async {
      final ctx = await open(LiveTvServer(tester)..record(), phone: phone, textScale: textScale);
      await ctx.shoot('channels_${name.replaceAll(' ', '_')}');

      expect(find.text('Show 1-0').hitTestable(), findsOneWidget);
      expectTargets(tester);
      await ctx.finish();
    });
  }

  testWidgets('a screen reader says the name of a channel once, before its number', (tester) async {
    final semantics = tester.ensureSemantics();
    final ctx = await open(LiveTvServer(tester));

    final said = tester.getSemantics(find.text('2')).label.split('\n');
    expect(said.take(2), ['Channel 2', '2']);
    expect(said.where((word) => word == 'Channel 2'), hasLength(1));
    semantics.dispose();
    await ctx.finish();
  });

  testWidgets('a screen reader says that what is on is recorded', (tester) async {
    final semantics = tester.ensureSemantics();
    final ctx = await open(LiveTvServer(tester)..record());

    expect(tester.getSemantics(find.text('2')).label, contains('Recording now'));
    semantics.dispose();
    await ctx.finish();
  });

  for (final (plan, isOn, word) in [
    (RecordingPlan.single, true, 'Recording now'),
    (RecordingPlan.series, false, 'Will be recorded'),
    (RecordingPlan.skipped, true, 'Not recorded this time'),
  ]) {
    testWidgets('the mark of a recording says: $word', (tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: PlanMark(plan: plan, isOn: isOn),
        ),
      );

      expect(find.bySemanticsLabel(word), findsOneWidget);
    });
  }

  testWidgets('a tap watches the channel, and holding a finger on it opens its menu', (tester) async {
    final ctx = await open(LiveTvServer(tester));

    await ctx.fingers.hold(tester.getCenter(find.text('Show 3-0')));
    await ctx.settle();
    expect(find.text(t('channel_programmes')), findsOneWidget);
    expect(ctx.server.to('/Items/c3/PlaybackInfo'), isEmpty);
    await ctx.back();

    await ctx.fingers.tap(tester.getCenter(find.text('Show 3-0')));
    await ctx.settle();
    expect(ctx.server.to('/Items/c3/PlaybackInfo'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('every channel in sight says what is on, however far a finger throws the list', (tester) async {
    final ctx = await open(LiveTvServer(tester, channels: 900), phone: const Size(820, 1180));
    for (var i = 0; i < 4; i++) {
      await ctx.fingers.throwAcross(const Offset(400, 1000), const Offset(400, 300));
      await ctx.settle(const Duration(seconds: 3));
    }

    final names = [
      for (final name in tester.widgetList<Text>(find.textContaining(RegExp(r'^Channel \d+$')))) name.data!,
    ];
    expect(names.length, greaterThan(9));
    expect(names, isNot(contains('Channel 20')));
    for (final name in names) {
      expect(find.text('Show ${name.substring(8)}-0'), findsOneWidget, reason: name);
    }
    await ctx.finish();
  });

  testWidgets('what is over gives way to the next, and the list stays where it is', (tester) async {
    final server = LiveTvServer(tester, channels: 40);
    final change = server.start.add(const Duration(minutes: 3)).toUtc().toIso8601String();
    server.changed.addAll({
      '7-0': {'EndDate': change},
      '7-1': {'StartDate': change},
    });
    final ctx = await open(server);
    await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 450));
    await ctx.settle();
    final before = topOf(tester, 'Channel 7');

    expect(find.text('Show 7-0'), findsOneWidget);

    await ctx.settle(const Duration(minutes: 3));

    expect(find.text('Show 7-0'), findsNothing);
    expect(find.text('Show 7-1'), findsOneWidget);
    expect(topOf(tester, 'Channel 7'), before);
    await ctx.finish();
  });

  group('the choice of channels', () {
    Future<void> tap(TestContext ctx, Finder what) async {
      await ctx.fingers.tap(ctx.tester.getCenter(what));
      await ctx.settle();
    }

    /// Whether only favourites were asked for the last time.
    bool isAskedForFavourites(TestContext ctx) =>
        ctx.server.to('/LiveTv/Channels').last.uri.queryParameters['isFavorite'] == 'true';

    ChannelFilter kept(TestContext ctx) => PersonPreferences(ctx.platform.store, 's1/u1').channelFilter.value;

    testWidgets('holds after another place, and when a phone has ended the app meanwhile', (tester) async {
      final ctx = await open(LiveTvServer(tester));
      await tap(ctx, find.byIcon(AppIcons.filter));
      await tap(ctx, find.text(t('channels_favorites')));
      expect(isAskedForFavourites(ctx), isTrue);

      await tap(ctx, find.text(t('home')).last);
      await tap(ctx, find.text('Live TV').last);
      expect(ctx.session.guide.filter.value, ChannelFilter.favorites);
      await ctx.finish();

      final later = LiveTvServer(tester);
      PersonPreferences(later.context.platform.store, 's1/u1').channelFilter.value = kept(ctx);
      final next = await open(later);
      expect(isAskedForFavourites(next), isTrue);
      await next.finish();
    });

    for (final (name, message) in [('channels_favorites', 'favorites_hint'), ('channels_kids', 'list_no_match')]) {
      testWidgets('says what to do where there are none: $name', (tester) async {
        final ctx = await open(LiveTvServer(tester));
        ctx.server.answers['GET /LiveTv/Channels'] = newPage(const []);
        await tap(ctx, find.byIcon(AppIcons.filter));
        await tap(ctx, find.text(t(name)));

        expect(find.text(t(message)), findsOneWidget);
        await ctx.finish();
      });
    }

    testWidgets('begins anew with the app on a TV', (tester) async {
      final ctx = await LiveTvServer(tester).open(tab: LiveTvTab.channels);
      await ctx.press([up, select, down, select]);
      expect(isAskedForFavourites(ctx), isTrue);

      expect(kept(ctx), ChannelFilter.all);
      await ctx.finish();
    });
  });
}
