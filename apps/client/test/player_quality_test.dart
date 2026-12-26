import 'dart:async';

import 'package:client/components/step_row.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'converting_server.dart';
import 'episodes.dart';
import 'harness.dart';

const _own = CustomQuality(codec: 'av1', lines: 1080, most: 4000000);

const _codecs = ['h264', 'hevc', 'av1'];

void main() {
  /// A video that stands still would be opened again with something else.
  late Timer goingOn;

  Future<void> finish(TestContext ctx) async {
    goingOn.cancel();
    await ctx.finish();
  }

  Future<(TestContext, ConvertingServer)> play(
    WidgetTester tester, {
    UserPolicy? policy,
    CustomQuality? last,
    Quality quality = Quality.best,
    Set<String> switchedOff = const {},
    Map<String, Object?>? title,
    Size? window,
    Size? phone,
  }) async {
    final first = title ?? newEpisode(1);
    final ctx = TestContext(tester, {
      ...newSeriesAnswers(policy: policy),
      'GET /Items/e1': first,
      'GET /Shows/series/Episodes': newPage([first, newEpisode(2)]),
    });
    ctx.platform
      ..videoCodecs = _codecs
      ..segmentCodecs = _codecs;
    if (last != null) {
      PersonPreferences(ctx.platform.store, 's1/u1').customQuality.value = last;
    }
    await ctx.start(window: window, phone: phone);
    ctx.services.preferences.quality.value = quality;
    final server = ConvertingServer(ctx, [first, newEpisode(2)])..switchedOff = switchedOff;
    goingOn = Timer.periodic(const Duration(milliseconds: 500), (_) {
      ctx.platform.player.sessions.lastOrNull?.position =
          const Duration(minutes: 5) + const Duration(milliseconds: 500) * goingOn.tick;
    });
    await ctx.play(first);
    return (ctx, server);
  }

  Future<void> openMore(TestContext ctx) async {
    await ctx.press([up, down, for (var i = 0; i < 10; i++) right, select]);
    expect(find.text('More'), findsWidgets);
  }

  Future<void> openQuality(TestContext ctx) async {
    await openMore(ctx);
    await ctx.choose('Quality');
  }

  PlaybackState stateOf(TestContext ctx) => ctx.session.player.playback.state.value;

  bool isConverted(TestContext ctx) => ctx.platform.player.sessions.last.uri!.path.endsWith('.m3u8');

  bool isPageOpen() => find.byType(StepRow).evaluate().isNotEmpty;

  testWidgets('stands at the end of the list, and nothing is asked for whoever does not open it', (tester) async {
    final (ctx, server) = await play(tester);
    final before = ctx.server.requests.length;
    await openQuality(ctx);

    expect(ctx.choices.take(3), ['Best for this TV', 'As fast as the connection allows', 'Up to 8 Mbps']);
    expect(ctx.choices.last, 'Custom…');
    expect(ctx.server.requests.skip(before).where((request) => request.uri.path.contains('PlaybackInfo')), isEmpty);
    expect(server.asked, 0);
    await ctx.shoot('player-list');
    await finish(ctx);
  });

  testWidgets('says what the server will make of this very title, and then holds', (tester) async {
    final (ctx, server) = await play(tester);
    await openQuality(ctx);
    await ctx.choose('Custom…');
    expect(isPageOpen(), isTrue);
    expect(find.textContaining('Your server will make: H.264 · 1080p'), findsOneWidget);
    expect(isConverted(ctx), isFalse, reason: 'nothing begins before somebody says so');

    await ctx.press([right, right, right, down, left, left, left]);
    expect(find.textContaining('Your server will make: AV1 · 1080p · about'), findsOneWidget);
    await ctx.shoot('player-custom-tv');
    await ctx.press([down, down, select]);

    const custom = CustomQuality(codec: 'av1', lines: 1080, most: 8000000);
    expect(stateOf(ctx).custom, custom);
    expect(ctx.session.preferences.customQuality.value, custom);
    expect(ctx.services.preferences.quality.value, const Quality.custom(custom));
    expect(isConverted(ctx), isTrue);
    expect(ctx.platform.player.sessions.last.uri!.queryParameters, containsPair('VideoCodec', startsWith('av1')));
    expect(server.asked, isNot(0));

    await openMore(ctx);
    expect(find.text('Custom: AV1 · 1080p · 8 Mbps'), findsOneWidget);
    await ctx.choose('Quality');
    expect(ctx.choices.last, 'Custom: AV1 · 1080p · 8 Mbps');
    expect(ctx.isHighlighted('Custom: AV1 · 1080p · 8 Mbps'), isTrue);
    await ctx.shoot('player-list-custom');
    await finish(ctx);
  });

  testWidgets('is left as it was by going back', (tester) async {
    final (ctx, _) = await play(tester);
    await openQuality(ctx);
    await ctx.choose('Custom…');
    await ctx.press([right]);
    await ctx.back();

    expect(isPageOpen(), isFalse);
    expect(stateOf(ctx).quality, Quality.best);
    expect(ctx.session.preferences.customQuality.value, isNull);
    expect(isConverted(ctx), isFalse);
    await finish(ctx);
  });

  testWidgets('is there again with one press for whoever had one', (tester) async {
    final (ctx, _) = await play(tester, last: _own);
    await openQuality(ctx);
    expect(find.text('AV1 · 1080p · 4 Mbps'), findsOneWidget);

    await ctx.choose('Custom…');
    await ctx.press([select]);

    expect(stateOf(ctx).custom, _own);
    await finish(ctx);
  });

  testWidgets('says why something else comes, and to an administrator where that is changed', (tester) async {
    final (ctx, _) = await play(
      tester,
      last: _own,
      switchedOff: {'av1'},
      policy: UserPolicy.of(isAdministrator: true, enableVideoPlaybackTranscoding: true),
    );
    await openQuality(ctx);
    await ctx.choose('Custom…');

    expect(find.textContaining('Your server will make: H.264 · 1080p'), findsOneWidget);
    expect(find.text('AV1 is switched off on your server, so it sends H.264.'), findsOneWidget);
    expect(find.text('You can switch it on in the Dashboard, under Playback, Transcoding.'), findsOneWidget);
    expect(find.text('Switched off on your server'), findsOneWidget);
    await ctx.shoot('player-custom-off');
    await finish(ctx);
  });

  testWidgets('says so where the file is like that already', (tester) async {
    final (ctx, _) = await play(tester, last: const CustomQuality(codec: 'h264', most: 20000000));
    await openQuality(ctx);
    await ctx.choose('Custom…');

    expect(find.textContaining('The file is like this already'), findsOneWidget);
    await ctx.press([select]);
    expect(stateOf(ctx).method, PlayMethod.directPlay);
    await finish(ctx);
  });

  testWidgets('is within reach for a small file, for which there is nothing smaller to choose', (tester) async {
    final small = newEpisode(1);
    ((small['MediaSources']! as List<Object?>).first! as Map<String, Object?>)['Bitrate'] = 400000;
    final (ctx, _) = await play(tester, title: small);

    await openQuality(ctx);
    expect(ctx.choices, ['Best for this TV', 'As fast as the connection allows', 'Custom…']);
    await ctx.shoot('player-list-small');
    await ctx.choose('Custom…');
    expect(find.text('300 kbps'), findsOneWidget);
    await ctx.press([down, down, down, select]);
    expect(stateOf(ctx).custom, const CustomQuality(most: 300000));

    await openQuality(ctx);
    expect(ctx.choices.last, 'Custom: 300 kbps');
    await ctx.choose('Best for this TV');
    expect(stateOf(ctx).quality, Quality.best);
    await finish(ctx);
  });
}
