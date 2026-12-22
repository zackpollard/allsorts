import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/channel_list.dart';
import 'package:client/screens/live_tv/channel_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'live_tv_server.dart';

void main() {
  /// Watches channel 1, with the list of channels open over it and the remote on channel 2.
  Future<TestContext> openList(LiveTvServer server) async {
    final ctx = await server.open();
    await ctx.press([select]);
    await ctx.settle(controlsTimeout * 1.5);
    await ctx.press([down]);
    await ctx.press([down]);
    expect(highlighted(ctx.tester), 'Channel 2');
    return ctx;
  }

  int opened(TestContext ctx, int channel) => ctx.server.to('/Items/c$channel/PlaybackInfo').length;

  group('whatever is open over the video goes away', () {
    testWidgets('when a channel is watched from its page', (tester) async {
      final ctx = await openList(LiveTvServer(tester));
      await ctx.hold(select);
      await ctx.choose(t('channel_programmes'));
      expect(find.byType(ChannelScreen), findsOneWidget);

      await ctx.press([select]);

      expect(opened(ctx, 2), 1);
      expect(find.byType(ChannelScreen), findsNothing);
      expect(find.byType(ChannelList), findsNothing);
      await ctx.finish();
    });

    testWidgets('when a channel is watched from its menu', (tester) async {
      final ctx = await openList(LiveTvServer(tester));
      await ctx.hold(select);
      await ctx.choose(t('watch'));

      expect(opened(ctx, 2), 1);
      expect(find.byType(ChannelList), findsNothing);
      await ctx.finish();
    });

    testWidgets('when a recording is watched from its start', (tester) async {
      final ctx = await openList(LiveTvServer(tester)..record());
      await ctx.hold(select);
      await ctx.choose(t('channel_programmes'));
      await ctx.press([right, select]);
      await ctx.press([right, select]);

      expect(ctx.server.to('/Items/r1/PlaybackInfo'), hasLength(1));
      expect(find.byType(ChannelScreen), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('the list stays open while the last channel key is still tuning in', (tester) async {
    final ctx = await LiveTvServer(tester).open();
    await ctx.press([select]);
    await ctx.settle(controlsTimeout * 1.5);

    await ctx.press([LogicalKeyboardKey.channelUp, down]);

    expect(opened(ctx, 2), 1);
    expect(find.byType(ChannelList), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the pause key does not change the channel from the list', (tester) async {
    final ctx = await openList(LiveTvServer(tester));

    await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

    expect(opened(ctx, 2), 0);
    await ctx.finish();
  });

  testWidgets('the pause key does not change the channel from the guide', (tester) async {
    final ctx = await LiveTvServer(tester).open();
    await ctx.press([select]);
    await ctx.settle(controlsTimeout * 1.5);
    await ctx.press([select]);
    await ctx.press([right, right, right, select]);
    expect(find.text(t('channels_all')), findsOneWidget);

    await ctx.press([down, LogicalKeyboardKey.mediaPlayPause]);

    expect(opened(ctx, 2), 0);
    await ctx.finish();
  });
}
