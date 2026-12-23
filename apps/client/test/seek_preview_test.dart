import 'package:client/screens/player/seek_preview.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _length = Duration(minutes: 10);

/// Four pictures on a sheet, each for as long as one press on right.
const _film = <String, Object?>{
  'Id': 'night',
  'Name': 'Night drive',
  'Type': 'Movie',
  'MediaType': 'Video',
  'RunTimeTicks': 6000000000,
  'Trickplay': {
    'night': {
      '320': {'Width': 320, 'Height': 180, 'TileWidth': 2, 'TileHeight': 2, 'ThumbnailCount': 20, 'Interval': 30000},
    },
  },
  'MediaSources': [
    {
      'Id': 'night',
      'Container': 'mkv',
      'RunTimeTicks': 6000000000,
      'SupportsDirectPlay': true,
      'MediaStreams': <Object>[],
    },
  ],
};

void main() {
  const right = LogicalKeyboardKey.arrowRight;
  const left = LogicalKeyboardKey.arrowLeft;
  late PictureServer pictures;

  Future<TestContext> play(WidgetTester tester) async {
    expect(_length.inTicks, _film['RunTimeTicks']);
    final ctx = TestContext(tester, {
      'POST /Items/night/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': _film['MediaSources']},
    });
    pictures = ctx.servePictures();
    await ctx.start();
    await ctx.play(_film);
    return ctx;
  }

  /// Moves the mark, and leaves it there.
  Future<void> move(TestContext ctx, LogicalKeyboardKey key) async {
    await ctx.tester.sendKeyEvent(key);
    await ctx.tester.pump();
    await ctx.settlePictures();
  }

  List<String> sheets() => [
    for (final request in pictures.requests)
      if (request.path.contains('/Trickplay/')) request.pathSegments.last,
  ];

  /// How the picture on screen was drawn, or null while there is none.
  CustomPainter? drawn(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.descendant(of: find.byType(SeekPreviewImage), matching: find.byType(CustomPaint)))
      .firstOrNull
      ?.painter;

  testWidgets('fetches the next sheet once half of one is behind, the way the mark goes', (tester) async {
    final ctx = await play(tester);

    await move(ctx, right);
    expect(sheets(), ['0.jpg']);
    await move(ctx, right);
    expect(sheets(), ['0.jpg', '1.jpg']);
    for (var i = 0; i < 2; i++) {
      await move(ctx, right);
    }

    expect(sheets(), ['0.jpg', '1.jpg'], reason: 'the mark is early on the second');
    await ctx.finish();
  });

  testWidgets('keeps the last picture until the next sheet is there', (tester) async {
    final ctx = await play(tester);
    await move(ctx, right);
    final before = drawn(tester);
    expect(before, isNotNull);

    pictures.isSilent = true;
    for (var i = 0; i < 4; i++) {
      await move(ctx, right);
    }
    final kept = drawn(tester)!;
    expect(find.text('2:30'), findsWidgets);
    expect(kept.shouldRepaint(before!), isTrue, reason: 'the last one of the sheet, not the first');

    pictures.isSilent = false;
    await move(ctx, right);
    expect(drawn(tester)!.shouldRepaint(kept), isFalse, reason: 'still on its way');
    for (var i = 0; i < 10; i++) {
      await move(ctx, left);
    }
    expect(drawn(tester)!.shouldRepaint(kept), isTrue, reason: 'back on the first sheet');
    await ctx.finish();
  });

  testWidgets('comes from the other address of the server when the one in use falls silent', (tester) async {
    final ctx = await play(tester);
    await ctx.addAddress('https://films.example.org', silentHost: () => pictures.silentHost);
    pictures.silentHost = 'server';

    await move(ctx, right);
    expect(drawn(tester), isNull);
    // Without another press the video goes to the place, and there is nothing to preview any more.
    for (final key in [right, left, right, left]) {
      await ctx.settle((addressDoubtDelay + sureAddressHeadStart) ~/ 4);
      await move(ctx, key);
    }

    expect(drawn(tester), isNotNull);
    await ctx.finish();
  });

  testWidgets('shows none rather than one of another place', (tester) async {
    final ctx = await play(tester);
    await move(ctx, right);
    pictures.isDown = true;

    for (var i = 0; i < 4; i++) {
      await move(ctx, right);
    }

    expect(find.byType(SeekPreviewImage), findsOneWidget);
    expect(drawn(tester), isNull);
    await ctx.finish();
  });
}
