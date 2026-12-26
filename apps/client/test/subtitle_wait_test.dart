import 'package:client/i18n.dart';
import 'package:client/screens/player/subtitle_wait.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _words = 'Your server is getting the subtitles out of the video';
const _wayOut = 'Under Subtitles you can have them drawn into the video instead';

void main() {
  setUp(loadStrings);

  Future<void> show(
    WidgetTester tester, {
    Duration ago = Duration.zero,
    bool hasControls = false,
    bool canDrawIn = false,
    EdgeInsets insets = EdgeInsets.zero,
  }) {
    final start = tester.binding.clock.now().subtract(ago);
    return tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SubtitleWait(
          measure: () => tester.binding.clock.now().difference(start),
          insets: insets,
          hasControls: hasControls,
          canDrawIn: canDrawIn,
        ),
      ),
    );
  }

  testWidgets('says nothing about subtitles that come at once, and after a moment how long it takes', (tester) async {
    await show(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(Text), findsNothing);

    await tester.pump(const Duration(seconds: 2));

    expect(find.text(_words), findsOneWidget);
    expect(find.text('0:03 so far. They come by themselves'), findsOneWidget);
  });

  testWidgets('says after a while how to have them at once, where that is possible', (tester) async {
    for (final canDrawIn in [true, false]) {
      await show(tester, ago: const Duration(seconds: 21), canDrawIn: canDrawIn);
      await tester.pump();

      expect(find.textContaining(_wayOut), canDrawIn ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('leaves the picture alone after half a minute, unless the controls are out', (tester) async {
    const long = Duration(minutes: 4, seconds: 2);
    await show(tester, ago: long);
    expect(find.byType(Text), findsNothing);

    await show(tester, ago: long, hasControls: true);

    expect(find.text('4:02 so far. They come by themselves'), findsOneWidget);
  });

  testWidgets('stands above whatever is at the bottom', (tester) async {
    await show(tester, ago: const Duration(seconds: 5), insets: const EdgeInsets.only(bottom: 200));

    expect(tester.getBottomLeft(find.textContaining('so far')).dy, lessThan(400));
  });
}
