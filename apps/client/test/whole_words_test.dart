import 'package:client/components/whole_words.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _style = TextStyle(fontFamily: 'Figtree', fontSize: 40);

/// In a page that is [width] wide.
Future<RenderParagraph> _show(WidgetTester tester, String name, {required double width, double textScale = 1}) async {
  await tester.runAsync(TestContext.loadRealText);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Center(
          child: SizedBox(
            width: width,
            child: WholeWords(name, style: _style, maxLines: 9),
          ),
        ),
      ),
    ),
  );
  return tester.renderObject(find.byType(RichText));
}

double _sizeOf(RenderParagraph text) => text.textScaler.scale(text.text.style!.fontSize!);

void main() {
  testWidgets('a name is as large as it should be where every word fits', (tester) async {
    expect(_sizeOf(await _show(tester, 'A long tale of clocks', width: 300)), 40);
    expect(_sizeOf(await _show(tester, 'A long tale', width: 300, textScale: 2)), 80);
  });

  testWidgets('it gets smaller until its longest word fits', (tester) async {
    final text = await _show(tester, 'An extraordinarily long tale', width: 300, textScale: 2);

    expect(_sizeOf(text), inExclusiveRange(40, 80));
    expect(text.getMinIntrinsicWidth(double.infinity), lessThanOrEqualTo(300));
  });

  testWidgets('but not so small that nobody can read it, for a word that no page can hold', (tester) async {
    final text = await _show(tester, 'Rekorderinnerungen' * 4, width: 300, textScale: 2);

    expect(_sizeOf(text), 40);
    expect(text.size.width, lessThanOrEqualTo(300));
  });
}
