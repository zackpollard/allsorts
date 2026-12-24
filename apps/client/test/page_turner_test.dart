import 'package:client/components/page_turner.dart';
import 'package:client/constants.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget newPage(int page, {required bool reduceMotion}) => MediaQuery(
    data: MediaQueryData(reduceMotion: reduceMotion),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: PageTurner(
        direction: 1,
        textDirection: TextDirection.ltr,
        child: SizedBox.expand(key: ValueKey(page)),
      ),
    ),
  );

  for (final (name, reduceMotion, isAside) in [
    ('comes in from the side', false, true),
    ('stays in its place for someone who wants less movement', true, false),
  ]) {
    testWidgets('the next page $name', (tester) async {
      await tester.pumpWidget(newPage(1, reduceMotion: reduceMotion));
      await tester.pumpWidget(newPage(2, reduceMotion: reduceMotion));
      await tester.pump(scrollDuration * 0.2);

      expect(tester.getTopLeft(find.byKey(const ValueKey(2))).dx > 0, isAside);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(1)), findsNothing);
    });
  }
}
