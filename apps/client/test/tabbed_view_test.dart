import 'package:client/components/button_row.dart';
import 'package:client/components/tabbed_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  Future<FocusNode> show(
    WidgetTester tester, {
    FocusNode? content,
    String? initialId,
    List<String> tabs = const ['films', 'genres', 'studios'],
  }) async {
    final focusNode = content ?? FocusNode();
    if (content == null) {
      addTearDown(focusNode.dispose);
    }
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TabbedView(
          focusNode: focusNode,
          initialId: initialId,
          tabs: [
            for (final id in tabs)
              ViewTab(
                id: id,
                label: id,
                builder: (node) => ButtonRow(
                  focusNode: node,
                  isAutofocused: true,
                  actions: [RowAction(label: 'inside $id', onSelect: () {})],
                ),
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    return focusNode;
  }

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final key in keys) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
  }

  testWidgets('starts on the tab asked for, with the content focused', (tester) async {
    final content = await show(tester, initialId: 'genres');

    expect(find.text('inside genres'), findsOneWidget);
    expect(content.hasFocus, isTrue);
  });

  testWidgets('starts on the first tab when the one asked for is gone', (tester) async {
    await show(tester, initialId: 'playlists');

    expect(find.text('inside films'), findsOneWidget);
  });

  testWidgets('stays on its tab when they come in another order', (tester) async {
    final content = await show(tester, initialId: 'genres');
    await show(tester, content: content, tabs: ['genres', 'films', 'studios']);

    expect(find.text('inside genres'), findsOneWidget);
    await press(tester, [up, right, down]);
    expect(find.text('inside films'), findsOneWidget);
  });

  testWidgets('goes to the first tab when its own is gone', (tester) async {
    final content = await show(tester, initialId: 'studios');
    await show(tester, content: content, tabs: ['films', 'genres']);

    expect(find.text('inside films'), findsOneWidget);
  });

  testWidgets('up goes to the row, and down opens the highlighted tab at once', (tester) async {
    final content = await show(tester);

    await press(tester, [up]);
    expect(content.hasFocus, isFalse);
    await press(tester, [right, right, down]);

    expect(find.text('inside studios'), findsOneWidget);
    expect(content.hasFocus, isTrue);
  });

  testWidgets('leaves the content alone when the remote goes to the row and comes back', (tester) async {
    final content = await show(tester);

    final built = await countBuilt<TabbedView>(() async {
      await press(tester, [up]);
      await press(tester, [right, left]);
      await press(tester, [down]);
    });

    expect((built, content.hasFocus), (0, true));
  });
}
