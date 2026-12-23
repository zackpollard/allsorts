import 'package:client/components/button_row.dart';
import 'package:client/components/section_column.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

RowAction newAction(String label) => RowAction(label: label, onSelect: () {});

/// The button the remote is on.
String? highlighted(WidgetTester tester) {
  final row = tester.widget<ButtonRow>(find.byType(ButtonRow));
  for (final action in row.actions) {
    final box = tester.widget<Container>(find.ancestor(of: find.text(action.label), matching: find.byType(Container)));
    if ((box.decoration! as BoxDecoration).color == const Color(0xFFFFFFFF)) {
      return action.label;
    }
  }
  return null;
}

void main() {
  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(data: const MediaQueryData(), child: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  testWidgets('keeps the highlighted button in view when the screen gets narrower', (tester) async {
    addTearDown(tester.view.reset);
    final row = Align(
      alignment: Alignment.topLeft,
      child: ButtonRow(isAutofocused: true, actions: [for (var i = 0; i < 12; i++) newAction('button $i')]),
    );
    Future<void> showOn(double width) async {
      tester.view
        ..physicalSize = Size(width, 600)
        ..devicePixelRatio = 1;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery.fromView(view: tester.view, child: row),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showOn(4000);
    for (var i = 0; i < 8; i++) {
      await press(tester, right);
    }
    await showOn(600);

    expect(highlighted(tester), 'button 8');
    expect(tester.getCenter(find.text('button 8')).dx, inInclusiveRange(0, 600));
  });

  testWidgets('moving along a row leaves the page where it is', (tester) async {
    await show(
      tester,
      SectionColumn(
        sections: [
          Section(
            height: 500,
            builder: (node, {required isAutofocused}) => Align(
              alignment: Alignment.bottomLeft,
              child: ButtonRow(
                focusNode: node,
                isAutofocused: isAutofocused,
                actions: [newAction('one'), newAction('two')],
              ),
            ),
          ),
          Section(height: 900, builder: (node, {required isAutofocused}) => const SizedBox()),
        ],
      ),
    );
    final top = tester.getTopLeft(find.text('one')).dy;

    await press(tester, right);

    expect(tester.getTopLeft(find.text('one')).dy, top);
  });

  testWidgets('the highlight stays on its button when others come and go', (tester) async {
    Widget newRow(List<String> labels) =>
        ButtonRow(isAutofocused: true, actions: [for (final label in labels) newAction(label)]);
    await show(tester, newRow(['Resume', 'From the start', 'Watched', 'Favourite']));
    await press(tester, right);
    await press(tester, right);
    expect(highlighted(tester), 'Watched');

    await show(tester, newRow(['Play', 'Watched', 'Favourite']));
    expect(highlighted(tester), 'Watched');

    await show(tester, newRow(['Play']));
    expect(highlighted(tester), 'Play');
  });

  testWidgets('a button brings the highlight to itself once for each reason', (tester) async {
    Widget newRow(Object? reason) => ButtonRow(
      isAutofocused: true,
      actions: [
        newAction('Play'),
        RowAction(label: 'Next', summons: reason, onSelect: () {}),
      ],
    );
    await show(tester, newRow(null));
    expect(highlighted(tester), 'Play');

    await show(tester, newRow('first end'));
    expect(highlighted(tester), 'Next');

    await press(tester, left);
    await show(tester, newRow('first end'));
    expect(highlighted(tester), 'Play');

    await show(tester, newRow('second end'));
    expect(highlighted(tester), 'Next');
  });

  testWidgets('a row nobody has been to yet begins with its first button', (tester) async {
    final other = FocusNode();
    addTearDown(other.dispose);
    Widget newRow(List<String> labels) => Column(
      children: [
        Focus(focusNode: other, autofocus: true, child: const SizedBox()),
        ButtonRow(actions: [for (final label in labels) newAction(label)]),
      ],
    );
    await show(tester, newRow(['More']));

    await show(tester, newRow(['Audio', 'More']));
    other.nextFocus();
    await tester.pumpAndSettle();

    expect(highlighted(tester), 'Audio');
  });

  testWidgets('a quiet row keeps its place when a button comes in front while a menu is open', (tester) async {
    final row = FocusNode();
    final menu = FocusNode();
    addTearDown(row.dispose);
    addTearDown(menu.dispose);
    Widget newRow(List<String> labels) => Column(
      children: [
        ButtonRow(
          focusNode: row,
          isAutofocused: true,
          isQuiet: true,
          actions: [for (final label in labels) newAction(label)],
        ),
        Focus(focusNode: menu, child: const SizedBox()),
      ],
    );
    await show(tester, newRow(['Audio', 'More']));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    menu.requestFocus();
    await tester.pumpAndSettle();

    await show(tester, newRow(['Go to live', 'Audio', 'More']));
    row.requestFocus();
    await tester.pumpAndSettle();

    expect(highlighted(tester), 'More');
  });

  testWidgets('a quiet row begins at what is open, also when that is far away', (tester) async {
    final row = FocusNode();
    addTearDown(row.dispose);
    await show(
      tester,
      Column(
        children: [
          ButtonRow(
            focusNode: row,
            isQuiet: true,
            actions: [for (var i = 1; i <= 30; i++) RowAction(label: 'Season $i', isOn: i == 28, onSelect: () {})],
          ),
        ],
      ),
    );

    row.requestFocus();
    await tester.pumpAndSettle();

    expect(highlighted(tester), 'Season 28');
    expect(tester.getRect(find.text('Season 28')).right, lessThanOrEqualTo(800));
  });

  testWidgets('a highlight that has already moved on is not taken back to what has just opened', (tester) async {
    Widget newRow(int open) => ButtonRow(
      isAutofocused: true,
      isQuiet: true,
      actions: [for (var i = 0; i < 4; i++) RowAction(label: '$i', isOn: i == open, onSelect: () {})],
    );
    await show(tester, newRow(0));
    await press(tester, LogicalKeyboardKey.arrowRight);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await show(tester, newRow(1));

    expect(highlighted(tester), '2');
  });
}
