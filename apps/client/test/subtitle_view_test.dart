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
}
