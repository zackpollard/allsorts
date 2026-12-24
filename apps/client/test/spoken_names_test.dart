import 'package:client/components/button_row.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/components/row_list.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const size = Size(100, 100);
  for (final (name, part, spoken) in [
    (
      'a card',
      const PictureCard(size: size, picture: SizedBox(), title: 'Harbour', detail: '2019', isFocused: false),
      'Harbour\n2019',
    ),
    (
      'a row',
      const PictureRow(pictureSize: size, picture: SizedBox(), title: 'Harbour', detail: '2019', isFocused: false),
      'Harbour\n2019',
    ),
    (
      'a button',
      ButtonRow(
        actions: [RowAction(label: 'Reviews', count: 3, onSelect: () {})],
      ),
      'Reviews 3',
    ),
  ]) {
    testWidgets('a screen reader says the name of $name once', (tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(800, 600)),
            child: Align(child: part),
          ),
        ),
      );

      expect(find.bySemanticsLabel(spoken), findsOneWidget);
    });
  }
}
