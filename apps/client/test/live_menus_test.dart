import 'package:client/constants.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/live_tv/channel_list.dart';
import 'package:client/screens/live_tv/channel_screen.dart';
import 'package:client/screens/live_tv/guide_view.dart';
import 'package:core/core.dart';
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

  /// Watches channel 1, with the guide open over it and the remote on that channel.
  Future<TestContext> openGuide(LiveTvServer server) async {
    final ctx = await server.open();
    await ctx.press([select]);
    await ctx.settle(controlsTimeout * 1.5);
    await ctx.press([select]);
    await ctx.press([right, right, right, select]);
    expect(find.text(t('channels_all')), findsOneWidget);
    return ctx;
  }

  Future<TestContext> openListOnFirst(LiveTvServer server) async {
    final ctx = await openList(server);
    await ctx.press([up]);
    return ctx;
  }

  for (final (name, open) in [('list', openListOnFirst), ('guide', openGuide)]) {
    testWidgets('the play key goes to the highlighted channel from the $name', (tester) async {
      final ctx = await open(LiveTvServer(tester));

      await ctx.press([down, LogicalKeyboardKey.mediaPlayPause]);

      expect(opened(ctx, 2), 1);
      expect(ctx.session.watch.channel.value!.id, 'c2');
      expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.playing);
      expect(find.byType(ChannelList), findsNothing);
      expect(find.byType(GuideView), findsNothing);
      await ctx.finish();
    });

    testWidgets('the play key pauses the channel that is on from the $name', (tester) async {
      final ctx = await open(LiveTvServer(tester));

      await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

      expect(ctx.session.player.playback.state.value.phase, PlaybackPhase.paused);
      expect(opened(ctx, 1), 1);
      await ctx.finish();
    });
  }
}
