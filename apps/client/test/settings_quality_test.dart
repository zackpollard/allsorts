import 'package:client/components/step_row.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'converting_server.dart';
import 'episodes.dart';
import 'harness.dart';

const _own = CustomQuality(codec: 'av1', lines: 1080, most: 4000000);

const _codecs = ['h264', 'hevc', 'av1'];

void main() {
  Future<(TestContext, ConvertingServer)> open(
    WidgetTester tester, {
    CustomQuality? last,
    Set<String> switchedOff = const {},
    Object? some,
    Size? window,
    Size? phone,
  }) async {
    final ctx = TestContext(tester, {
      'GET /Users/Me': {
        'Id': 'u1',
        'Name': 'Zed',
        'Policy': {'EnableVideoPlaybackTranscoding': true, 'EnableAudioPlaybackTranscoding': true},
      },
      'GET /Items': some ?? newPage([newEpisode(1)]),
      'GET /Items/e1': newEpisode(1),
    });
    ctx.platform
      ..videoCodecs = _codecs
      ..segmentCodecs = _codecs
      ..network = FakeNetwork();
    if (last != null) {
      PersonPreferences(ctx.platform.store, 's1/u1').customQuality.value = last;
    }
    await ctx.start(window: window, phone: phone);
    final server = ConvertingServer(ctx, [newEpisode(1)])..switchedOff = switchedOff;
    await ctx.openSettings('Playback');
    return (ctx, server);
  }

  /// It is the last one of a long list.
  Future<void> openCustom(TestContext ctx) => ctx.press([for (var i = 0; i < 20; i++) down, select]);

  bool isPageOpen() => find.byType(StepRow).evaluate().isNotEmpty;

  for (final (name, find) in [
    ('Quality on Wi-Fi at home', (DevicePreferences preferences) => preferences.quality),
    ('Quality on Wi-Fi away from home', (DevicePreferences preferences) => preferences.qualityAway),
    ('Quality on mobile data', (DevicePreferences preferences) => preferences.qualityCostly),
  ]) {
    testWidgets('${name.toLowerCase()} may be one that somebody puts together', (tester) async {
      final (ctx, server) = await open(tester);
      await ctx.choose(name);
      expect(ctx.choices.last, startsWith('Custom…'));
      expect(server.asked, 0);

      await openCustom(ctx);
      await ctx.press([right, down, left, down, down, select]);

      final DevicePreferences(:quality, :qualityAway, :qualityCostly) = ctx.services.preferences;
      final custom = find(ctx.services.preferences).value.custom!;
      expect(custom, const CustomQuality(codec: 'h264', lines: 2160, most: usualCustomBitrate));
      expect(ctx.session.preferences.customQuality.value, custom);
      expect([quality, qualityAway, qualityCostly].where((setting) => setting.value.custom != null), hasLength(1));
      await ctx.finish();
    });
  }

  testWidgets('one that somebody put together stands in the row and in the list', (tester) async {
    final (ctx, _) = await open(tester, last: _own);
    await ctx.choose('Quality on mobile data');
    await ctx.press([for (var i = 0; i < 20; i++) down]);
    expect(find.text('AV1 · 1080p · 4 Mbps'), findsOneWidget);
    await ctx.shoot('settings-list');

    await openCustom(ctx);
    await ctx.press([select]);
    expect(find.text('Custom: AV1 · 1080p · 4 Mbps'), findsOneWidget);
    await ctx.shoot('settings-row');

    await ctx.choose('Quality on mobile data');
    expect(ctx.choices.last, 'Custom: AV1 · 1080p · 4 Mbps');
    expect(ctx.isHighlighted('Custom: AV1 · 1080p · 4 Mbps'), isTrue);
    await ctx.press([for (var i = 0; i < 20; i++) up, select]);
    expect(ctx.services.preferences.qualityCostly.value, Quality.best);
    expect(ctx.session.preferences.customQuality.value, _own);
    await ctx.finish();
  });

  testWidgets('going back leaves the setting as it was', (tester) async {
    final (ctx, _) = await open(tester);
    await ctx.choose('Quality on Wi-Fi at home');
    await openCustom(ctx);
    await ctx.press([right]);
    await ctx.back();

    expect(isPageOpen(), isFalse);
    expect(ctx.services.preferences.quality.value, Quality.best);
    expect(ctx.session.preferences.customQuality.value, isNull);
    await ctx.finish();
  });

  testWidgets('no title is meant, so it says what holds for all, and which codecs are switched off', (tester) async {
    final (ctx, server) = await open(tester, last: _own, switchedOff: {'av1'});
    await ctx.choose('Quality on Wi-Fi at home');
    await openCustom(ctx);

    expect(find.textContaining('Your server will make'), findsNothing);
    expect(find.text('Switched off on your server'), findsOneWidget);
    expect(server.asked, greaterThan(0));
    await ctx.shoot('settings-custom-off');
    await ctx.finish();
  });

  testWidgets('it says nothing of switches that nobody could ask about', (tester) async {
    final (ctx, server) = await open(tester, last: _own, some: newPage(const []));
    await ctx.choose('Quality on Wi-Fi at home');
    await openCustom(ctx);

    expect(isPageOpen(), isTrue);
    expect(find.text('Switched off on your server'), findsNothing);
    expect(server.asked, 0);
    await ctx.finish();
  });
}
