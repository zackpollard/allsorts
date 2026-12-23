import 'package:client/components/row_list.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (screen, direction, left, right) in const [
    (1168.0, TextDirection.ltr, 0.0, 1168.0),
    (2000.0, TextDirection.ltr, 0.0, 1200.0),
    (2000.0, TextDirection.rtl, 800.0, 2000.0),
  ]) {
    testWidgets('rows on a screen of $screen (${direction.name}) are not too wide to be read across', (tester) async {
      tester.view
        ..physicalSize = Size(screen, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final node = FocusNode();
      addTearDown(node.dispose);

      await tester.pumpWidget(
        Directionality(
          textDirection: direction,
          child: RowList(
            count: 3,
            index: 0,
            extent: 80,
            focusNode: node,
            onMove: (_) {},
            onSelect: (_) {},
            builder: (_, _, {required isFocused}) => null,
          ),
        ),
      );

      final row = tester.getRect(find.byType(EmptyRow).first);
      expect((row.left, row.right), (left, right));
    });
  }
}
