import 'dart:async';

import 'package:client/components/pressable.dart';
import 'package:client/icons.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

/// The smallest that the window gets, and two that people have beside other windows.
const _windows = [Size(640, 360), Size(853, 480), Size(900, 600)];

void main() {
  Rect rectOf(WidgetTester tester, IconData icon) =>
      tester.getRect(find.ancestor(of: find.byIcon(icon), matching: find.byType(Pressable)).first);

  group('the buttons over a video', () {
    /// In order. The first three have a name, and so has the last one.
    const icons = [
      AppIcons.audio,
      AppIcons.subtitles,
      AppIcons.chapters,
      AppIcons.previous,
      AppIcons.next,
      AppIcons.favoriteBorder,
      AppIcons.more,
      AppIcons.volume,
      AppIcons.fullScreen,
    ];

    /// The second of three episodes, with everything to choose that there can be.
    Future<TestContext> play(WidgetTester tester, {Size? window}) async {
      final film = newFilm(2);
      final source = (film['MediaSources']! as List).cast<Map<String, Object?>>().single;
      final streams = [
        ...source['MediaStreams']! as List,
        {'Type': 'Subtitle', 'Index': 3, 'Codec': 'srt', 'DisplayTitle': 'English', 'IsTextSubtitleStream': true},
      ];
      final episode = {
        ...film,
        'Type': 'Episode',
        'Chapters': [
          for (var i = 0; i < 3; i++) {'Name': 'Part $i', 'StartPositionTicks': Duration(minutes: 30 * i).inTicks},
        ],
        'MediaSources': [
          {...source, 'MediaStreams': streams},
        ],
      };
      final ctx = TestContext(tester, {
        'GET /Items/m2': episode,
        'POST /Items/m2/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': episode['MediaSources']},
      });
      await ctx.start(window: window);
      unawaited(
        ctx.session.player.playAll([
          for (final item in [newFilm(1), episode, newFilm(3, extra: const {'Type': 'Episode'})]) BaseItemDto(item),
        ], start: 1),
      );
      await ctx.settle();
      return ctx;
    }

    for (final window in _windows) {
      testWidgets('are all there and apart in ${window.width.round()} × ${window.height.round()}', (tester) async {
        final ctx = await play(tester, window: window);

        final places = [for (final icon in icons) rectOf(tester, icon)];
        expect(places.first.left, greaterThan(0));
        for (final (index, place) in places.skip(1).indexed) {
          expect(place.left, greaterThan(places[index].right), reason: '${icons[index + 1]} lies over ${icons[index]}');
        }
        expect(places.last.right, lessThan(window.width));
        // The first ones keep their name.
        expect(find.text('Audio'), findsOneWidget);
        expect(find.text('More'), findsNothing);
        await ctx.finish();
      });
    }

    testWidgets('have their names back in a window that is made wider', (tester) async {
      final ctx = await play(tester, window: _windows[1]);

      tester.view.physicalSize = const Size(1280, 720);
      await ctx.settle();

      expect(find.text('Next episode'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('keep their names on a TV, where the remote brings the others', (tester) async {
      final ctx = await play(tester);
      ctx.services.zoomOf(ctx.session).value = DisplayZoom.levels.lastWhere((level) => level <= 125);
      await ctx.settle();

      expect(find.text('Next episode'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      await ctx.finish();
    });
  });
}
