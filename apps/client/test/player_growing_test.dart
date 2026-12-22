import 'package:client/scope.dart';
import 'package:client/screens/player/timeline.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

/// Two minutes have come in so far.
class _Relay implements PlaylistRelay {
  @override
  Future<String> read(Uri uri) async => uri.path.endsWith('master.m3u8')
      ? '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlive.m3u8?x=1\n'
      : [
          '#EXTM3U',
          '#EXT-X-TARGETDURATION:3',
          for (var i = 0; i < 40; i++) ...['#EXTINF:3.0, nodesc', 'x$i.ts?x=1'],
          '',
        ].join('\n');

  @override
  Future<Uri> offer(Future<String> Function() list) async => Uri.parse('http://127.0.0.1/list.m3u8');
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
    final ctx = await play(tester, BaseItemKind.recording, relay: _Relay());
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

  testWidgets('the mark of a running recording stops at what there is, and says it is live', (tester) async {
    final ctx = await play(tester, BaseItemKind.recording, relay: _Relay());

    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(right);
      await tester.pump();
    }

    // Above the mark, and at the end of the line.
    expect(find.text('Live'), findsNWidgets(2));
    expect(find.textContaining('2:0'), findsOneWidget);
    await ctx.settle(const Duration(seconds: 2));
    expect(find.text('Live'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a channel can be wound back', (tester) async {
    final ctx = await play(tester, BaseItemKind.tvChannel, relay: _Relay());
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

  testWidgets('goes by the clock when it is given the programme', (tester) async {
    final ctx = await play(tester, BaseItemKind.tvChannel, relay: _Relay());
    final session = ctx.session;
    final now = tester.binding.clock.now();
    final scrubber = Scrubber(player: session.player, profile: session.profile);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      ServicesScope(
        services: ctx.services,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: Timeline(
              player: session.player,
              scrubber: scrubber,
              focusNode: focus,
              programme: (
                start: DateTime(now.year, now.month, now.day, 20, 15),
                end: DateTime(now.year, now.month, now.day, 21, 45),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('20:15'), findsOneWidget);
    expect(find.text('21:45'), findsOneWidget);
    await ctx.finish();
  });
}
