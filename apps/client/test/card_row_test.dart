import 'package:client/components/card_row.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  final built = <int?>{};
  setUp(built.clear);

  /// Shows cards with the numbers in [cards], where null is one that is still loading.
  Future<void> show(
    WidgetTester tester,
    List<int?> cards, {
    int initialIndex = 0,
    Object? restartOn,
    FocusNode? node,
    Key? key,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: CardRow(
          key: key,
          count: cards.length,
          extent: 200,
          height: 100,
          focusNode: node,
          isAutofocused: true,
          initialIndex: initialIndex,
          restartOn: restartOn,
          heirOf: (id) => id == 2 ? 9 : null,
          idOf: (index) => cards[index],
          onSelect: (_) {},
          onPlay: (index) => index == 1,
          builder: (_, index, {required isFocused}) {
            built.add(cards[index]);
            return Text(isFocused ? '[${cards[index]}]' : '${cards[index]}');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('starts where told once the cards are there', (tester) async {
    await show(tester, [null, null, null]);

    await show(tester, [for (var i = 0; i < 40; i++) i], initialIndex: 25);

    expect(find.text('[25]'), findsOneWidget);
    await tester.sendKeyEvent(right);
    await tester.pumpAndSettle();
    expect(find.text('[26]'), findsOneWidget);
  });

  testWidgets('starts where told also when those that were loading went past the edge', (tester) async {
    await show(tester, List.filled(8, null));

    await show(tester, [for (var i = 0; i < 40; i++) i], initialIndex: 25);

    expect(find.text('[25]').hitTestable(), findsOneWidget);
    expect(built, isNot(contains(0)), reason: 'the row passes over it');
  });

  testWidgets('stays where it is when told to start elsewhere later', (tester) async {
    await show(tester, [1, 2, 3, 4], initialIndex: 1);

    await show(tester, [1, 2, 3, 4], initialIndex: 3);

    expect(find.text('[2]'), findsOneWidget);
  });

  testWidgets('starts anew when told to', (tester) async {
    await show(tester, [1, 2, 3, 4], restartOn: 'once');
    await tester.sendKeyEvent(right);

    await show(tester, [1, 2, 3, 4], initialIndex: 3, restartOn: 'again');
    expect(find.text('[4]'), findsOneWidget);
    await show(tester, [1, 2, 3, 4], restartOn: 'again');

    expect(find.text('[4]'), findsOneWidget);
  });

  testWidgets('goes to what takes the place of a card that has left', (tester) async {
    await show(tester, [1, 2, 3]);
    await tester.sendKeyEvent(right);

    await show(tester, [9, 1, 3]);

    expect(find.text('[9]'), findsOneWidget);
  });

  testWidgets('stays on the card with the focus when another comes before it', (tester) async {
    await show(tester, [1, 2]);

    await show(tester, [0, 1, 2]);

    expect(find.text('[1]'), findsOneWidget);
  });

  testWidgets('shows its highlight when it takes the place of a row with focus', (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await show(tester, [1], node: node, key: const ValueKey('old'));

    await show(tester, [2], node: node, key: const ValueKey('new'));

    expect(find.text('[2]'), findsOneWidget);
  });

  testWidgets('leaves the play key to others unless it plays the card', (tester) async {
    await show(tester, [1, 2]);

    expect(await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause), isFalse);
    await tester.sendKeyEvent(right);

    expect(await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause), isTrue);
  });
}
