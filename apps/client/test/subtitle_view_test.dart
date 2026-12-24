import 'package:client/components/tv_canvas.dart';
import 'package:client/screens/player/subtitle_view.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  /// How each piece of [line] is drawn, by its words.
  Future<Map<String, TextStyle>> draw(WidgetTester tester, String line, {SubtitleColor? color}) async {
    final preferences = PersonPreferences(MemoryStore(), 'person');
    if (color != null) {
      preferences.subtitleColor.value = color;
    }
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SubtitleView(
          text: SubtitleText(main: SubtitleWords.read(line)),
          preferences: preferences,
        ),
      ),
    );
    final pieces = <String, TextStyle>{};
    void collect(InlineSpan span, TextStyle around) {
      final TextSpan(:text, :children, :style) = span as TextSpan;
      final own = around.merge(style);
      if (text != null) {
        pieces[text] = own;
      }
      children?.forEach((child) => collect(child, own));
    }

    collect(tester.widget<RichText>(find.byType(RichText)).text, const TextStyle());
    return pieces;
  }

  testWidgets('keeps italics, bold and the colours of the file', (tester) async {
    final pieces = await draw(tester, '<i>Far</i><font color="#ffff00">Ann</font><b>loud</b>calm');

    expect(pieces['Far']!.fontStyle, FontStyle.italic);
    expect(pieces['Ann']!.color, const Color(0xFFFFFF00));
    expect(pieces['loud']!.fontWeight, FontWeight.w700);
    expect(pieces['calm']!.fontStyle, isNot(FontStyle.italic));
    expect(pieces['calm']!.color, subtitleColors[SubtitleColor.original]);
  });

  testWidgets('makes a colour too dark to read lighter', (tester) async {
    final pieces = await draw(tester, '<font color="#0000ff">Bo</font>');

    expect(pieces['Bo']!.color!.b, 1);
    expect(pieces['Bo']!.color!.r, closeTo(0.5, 0.01));
  });

  testWidgets('draws everything in the colour someone chose', (tester) async {
    final pieces = await draw(tester, '<i>Far</i><font color="#00ffff">Ann</font>', color: SubtitleColor.yellow);

    expect(pieces.values.map((style) => style.color).toSet(), {subtitleColors[SubtitleColor.yellow]});
    expect(pieces['Far']!.fontStyle, FontStyle.italic);
  });

  testWidgets('has all its lines above what is at the bottom, however little room there is', (tester) async {
    tester.view
      ..physicalSize = const Size(640, 360)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SubtitleView(
          text: SubtitleText(main: SubtitleWords.read('One\nTwo\nThree')),
          preferences: PersonPreferences(MemoryStore(), 'person'),
          insets: const EdgeInsets.only(bottom: 230),
        ),
      ),
    );

    final words = tester.getRect(find.byType(RichText));
    expect(words.height, greaterThan(100));
    expect(words.top, greaterThan(0));
    expect(words.bottom, lessThanOrEqualTo(360 - 230));
  });

  for (final (name, screen, isNear, heights) in const [
    ('on a TV they grow, and never get smaller', Size(1280, 720), false, {80: 1.0, 100: 1.0, 125: 1.25}),
    ('in a window they are as large as the picture asks for', Size(1920, 1080), true, {60: 1.5, 100: 1.5, 150: 1.5}),
    ('in a small window they stay readable', Size(1000, 600), true, {60: 0.78, 100: 1.0}),
  ]) {
    testWidgets('at every level, $name', (tester) async {
      tester.view
        ..physicalSize = screen
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final preferences = PersonPreferences(MemoryStore(), 'person');
      final line = SubtitleText(main: SubtitleWords.read('Quiet'));

      Future<Rect> draw(int zoom) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TvCanvas(
              zoom: zoom,
              isNear: isNear,
              child: SubtitleView(text: line, preferences: preferences),
            ),
          ),
        );
        return tester.getRect(find.byType(RichText));
      }

      const usual = 32 * 1.3;
      for (final MapEntry(key: zoom, value: height) in heights.entries) {
        final words = await draw(zoom);
        expect(words.height / usual, closeTo(height, 0.02), reason: '$zoom %');
        expect(screen.height - words.bottom, closeTo(48 * height, 1), reason: '$zoom %');
        expect(words.center.dx, closeTo(screen.width / 2, 0.5));
      }
    });
  }
}
