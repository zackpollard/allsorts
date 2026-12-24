import 'dart:async';

import 'package:client/screens/player/timeline.dart';
import 'package:client/screens/player_controls.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'live_tv_server.dart';

class _Director implements PlaybackDirector {
  @override
  Object? noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  /// Something that is being broadcast now. It takes half an hour, and began two minutes ago.
  Future<TestContext> play(WidgetTester tester, BaseItemKind type, {PlaylistRelay? relay}) async {
    final ctx = TestContext(tester, {
      'POST /Items/live/PlaybackInfo': {
        'PlaySessionId': 'p',
        'MediaSources': [
          {'Id': 'live1', 'IsInfiniteStream': true, 'TranscodingUrl': '/videos/live/master.m3u8'},
        ],
      },
    });
    ctx.platform.relay = relay;
    await ctx.start();
    final start = tester.binding.clock.now().subtract(const Duration(minutes: 2));
    await ctx.play({
      'Id': 'live',
      'Name': 'The Evening Show',
      'Type': type.value,
      'MediaType': 'Video',
      'ParentIndexNumber': 2,
      'IndexNumber': 4,
      'StartDate': start.toIso8601String(),
      'EndDate': start.add(const Duration(minutes: 30)).toIso8601String(),
      'MediaSources': [
        {'Id': 'live', 'Type': 'Placeholder'},
      ],
    });
    await ctx.settle();
    return ctx;
  }

  testWidgets('a running recording starts at its beginning, and offers the way to live', (tester) async {
    final ctx = await play(tester, BaseItemKind.recording, relay: FakeRelay());
    expect(find.text('0:00'), findsOneWidget);
    expect(find.textContaining('-2:0'), findsOneWidget);
    expect(find.textContaining('Ends at'), findsOneWidget);

    await ctx.press([down, select]);
    await ctx.settle(const Duration(seconds: 2));

    expect(ctx.session.player.playback.position.value, greaterThan(const Duration(seconds: 90)));
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('Go to live'), findsNothing);
    await ctx.finish();
  });

  testWidgets('a running recording says which episode it is', (tester) async {
    final ctx = await play(tester, BaseItemKind.recording, relay: FakeRelay());

    expect(find.text('The Evening Show'), findsOneWidget);
    expect(find.text('S2 E4'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the mark of a running recording stops at what there is, and says it is live', (tester) async {
    final ctx = await play(tester, BaseItemKind.recording, relay: FakeRelay());

    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(right);
      await tester.pump();
    }

    // Above the mark, and at the end of the line.
    expect(find.text('Live'), findsNWidgets(2));
    expect(find.textContaining('1:5'), findsOneWidget);
    await ctx.settle(const Duration(seconds: 2));
    expect(find.text('Live'), findsOneWidget);
    expect(find.textContaining('1:5'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a channel can be wound back', (tester) async {
    final ctx = await play(tester, BaseItemKind.tvChannel, relay: FakeRelay());
    ctx.platform.player.sessions.last.position = const Duration(minutes: 2);
    await ctx.settle();
    expect(find.text('Live'), findsOneWidget);

    await ctx.press([left, left, left, left]);
    await ctx.settle(const Duration(seconds: 2));

    expect(ctx.session.player.playback.isBehind, isTrue);
    expect(find.text('Go to live'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a channel has no timeline on a device that cannot wind it back', (tester) async {
    final ctx = await play(tester, BaseItemKind.tvChannel);

    expect(find.byType(Timeline), findsNothing);
    await ctx.press([right, right, right, right, select]);

    expect(find.text('Playback information'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a channel has no timeline while a group watches it', (tester) async {
    final ctx = await play(tester, BaseItemKind.tvChannel, relay: FakeRelay());
    expect(find.byType(Timeline), findsOneWidget);
    ctx.session.player.director = _Director();
    await ctx.settle(const Duration(minutes: 1));

    await ctx.press([select]);

    expect(find.byType(PlayerControls), findsOneWidget);
    expect(find.byType(Timeline), findsNothing);
    await ctx.finish();
  });

  testWidgets('goes by the clock when it is given the programme, and says how far behind it is', (tester) async {
    final ctx = await play(tester, BaseItemKind.tvChannel, relay: FakeRelay());
    ctx.platform.player.sessions.last.position = const Duration(minutes: 2);
    await ctx.settle();
    final session = ctx.session;
    final now = tester.binding.clock.now();
    final scrubber = Scrubber(player: session.player, profile: session.profile);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final timeline = Timeline(
      player: session.player,
      scrubber: scrubber,
      focusNode: focus,
      programme: (
        start: DateTime(now.year, now.month, now.day, 20, 15),
        end: DateTime(now.year, now.month, now.day, 21, 45),
      ),
    );
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => Center(child: timeline))));
    await tester.pumpAndSettle();

    expect(find.text('20:15'), findsOneWidget);
    expect(find.text('21:45'), findsOneWidget);

    // Wound back, it says how far behind the broadcast that is.
    unawaited(session.player.seekTo(Duration.zero));
    await tester.pump();
    expect(find.text('20:15'), findsOneWidget);
    expect(find.textContaining('-2:0'), findsOneWidget);
    expect(find.text('21:45'), findsNothing);

    // So does the mark, until it is at live.
    scrubber.move(1);
    await tester.pump();
    expect(find.textContaining('-1:3'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      scrubber.move(1);
    }
    await tester.pump();
    expect(find.text('21:45'), findsOneWidget);
    scrubber.cancel();
    await ctx.finish();
  });
}
