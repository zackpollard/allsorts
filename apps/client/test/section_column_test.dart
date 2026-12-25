import 'package:client/components/card_row.dart';
import 'package:client/components/section_column.dart';
import 'package:client/input/remote.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  /// Rows of cards named after the row, such as `films 3`. The highlighted one is upper case.
  late Map<String, List<String>> rows;
  final node = FocusNode();
  final other = FocusNode();

  Future<void> show(WidgetTester tester, {bool isLazy = false, bool isAutofocused = true}) async {
    tester.view
      ..physicalSize = const Size(1280, 500)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Focus(focusNode: other, child: const SizedBox()),
            SectionColumn(
              firstNode: node,
              isLazy: isLazy,
              isAutofocused: isAutofocused,
              sections: [
                for (final MapEntry(key: name, value: cards) in rows.entries)
                  Section(
                    id: name,
                    height: 300,
                    builder: (node, {required isAutofocused}) => CardRow(
                      focusNode: node,
                      isAutofocused: isAutofocused,
                      count: cards.length,
                      extent: 200,
                      height: 280,
                      idOf: (index) => cards[index],
                      onSelect: (_) {},
                      builder: (_, index, {required isFocused}) =>
                          Text(isFocused ? '$name ${cards[index]}'.toUpperCase() : '$name ${cards[index]}'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final key in keys) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  String? highlighted(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data!)
      .where((text) => text == text.toUpperCase())
      .firstOrNull;

  List<String> cards(int count) => [for (var i = 1; i <= count; i++) 'c$i'];

  setUp(() => rows = {'a': cards(20), 'b': cards(20), 'c': cards(20), 'd': cards(20)});

  for (final isLazy in [false, true]) {
    group(isLazy ? 'built when needed' : 'built at once', () {
      testWidgets('focus sent to the column goes to the row used last', (tester) async {
        await show(tester, isLazy: isLazy);
        await press(tester, [down, right]);
        expect(highlighted(tester), 'B C2');

        other.requestFocus();
        await tester.pumpAndSettle();
        expect(highlighted(tester), isNull);
        node.requestFocus();
        await tester.pumpAndSettle();

        expect(highlighted(tester), 'B C2');
      });

      testWidgets('the remote stays in its row when another comes in above', (tester) async {
        await show(tester, isLazy: isLazy);
        await press(tester, [down, right]);
        final place = tester.getTopLeft(find.text('B C2'));

        rows = {'new': cards(3), ...rows};
        await show(tester, isLazy: isLazy);

        expect(highlighted(tester), 'B C2');
        expect(tester.getTopLeft(find.text('B C2')), place);
        await press(tester, [up, up]);
        expect(highlighted(tester), 'NEW C1');
      });

      testWidgets('the row that takes the place of one that goes gets the remote', (tester) async {
        await show(tester, isLazy: isLazy);
        await press(tester, [down]);

        rows.remove('b');
        await show(tester, isLazy: isLazy);
        expect(highlighted(tester), 'C C1');
        rows
          ..remove('c')
          ..remove('d');
        await show(tester, isLazy: isLazy);
        expect(highlighted(tester), 'A C1');
      });

      testWidgets('the column holds the focus while it has no rows', (tester) async {
        final all = rows;
        await show(tester, isLazy: isLazy);

        rows = {};
        await show(tester, isLazy: isLazy);
        expect(node.hasPrimaryFocus, isTrue);
        rows = all;
        await show(tester, isLazy: isLazy);

        expect(highlighted(tester), 'A C1');
      });

      testWidgets('a row keeps its place after being scrolled far away', (tester) async {
        rows = {for (var i = 0; i < 30; i++) 'r$i': cards(20)};
        await show(tester, isLazy: isLazy);
        await press(tester, [right, right, right]);
        expect(highlighted(tester), 'R0 C4');

        await press(tester, [for (var i = 0; i < 20; i++) down]);
        expect(highlighted(tester), 'R20 C1');
        expect(find.textContaining('r0 '), isLazy ? findsNothing : findsWidgets);
        await press(tester, [for (var i = 0; i < 20; i++) up]);

        expect(highlighted(tester), 'R0 C4');
      });

      testWidgets('a row left at its end comes back as it was, without moving there', (tester) async {
        rows = {for (var i = 0; i < 30; i++) 'r$i': cards(20)};
        await show(tester, isLazy: isLazy);
        await press(tester, [for (var i = 0; i < 19; i++) right]);
        final place = tester.getTopLeft(find.text('R0 C20')).dx;
        await press(tester, [for (var i = 0; i < 20; i++) down]);

        await press(tester, [for (var i = 0; i < 17; i++) up]);
        final row = find.text('r0 c20', skipOffstage: false);
        expect(row, isLazy ? findsNothing : findsOneWidget);
        await tester.sendKeyEvent(up);
        final places = <double>{};
        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          places.addAll([
            for (final card in row.evaluate())
              tester.getTopLeft(find.byElementPredicate((element) => element == card, skipOffstage: false)).dx,
          ]);
        }
        expect(places, {place});
        await press(tester, [up, up]);

        expect(highlighted(tester), 'R0 C20');
      });

      testWidgets('a row that changed out of sight still has the remote on the same card', (tester) async {
        rows = {for (var i = 0; i < 30; i++) 'r$i': cards(20)};
        await show(tester, isLazy: isLazy);
        await press(tester, [right, right, right]);
        await press(tester, [for (var i = 0; i < 20; i++) down]);

        rows['r0'] = ['c9', ...cards(8)];
        await show(tester, isLazy: isLazy);
        expect(highlighted(tester), 'R20 C1');
        await press(tester, [for (var i = 0; i < 20; i++) up]);

        expect(highlighted(tester), 'R0 C4');
      });
    });
  }

  group('a row', () {
    testWidgets('stays on the same card when others come or go before it', (tester) async {
      await show(tester);
      await press(tester, [right, right]);
      expect(highlighted(tester), 'A C3');

      rows['a'] = ['x', 'y', ...cards(20)];
      await show(tester);
      expect(highlighted(tester), 'A C3');
      rows['a'] = cards(20).sublist(1);
      await show(tester);

      expect(highlighted(tester), 'A C3');
      await press(tester, [left]);
      expect(highlighted(tester), 'A C2');
    });

    testWidgets('goes to the card that takes the place of the highlighted one', (tester) async {
      await show(tester);
      await press(tester, [right]);

      rows['a'] = ['c1', 'c3'];
      await show(tester);
      expect(highlighted(tester), 'A C3');
      rows['a'] = ['c1'];
      await show(tester);

      expect(highlighted(tester), 'A C1');
    });

    testWidgets('starts with what is newest until the remote has been there', (tester) async {
      await show(tester);

      rows['b'] = ['x', ...cards(20)];
      await show(tester);
      await press(tester, [down]);

      expect(highlighted(tester), 'B X');
    });
  });

  group('a page', () {
    /// Shows sections by name. Those starting with + belong to the one above, and in those starting with - there
    /// is nothing for the remote.
    Future<void> showPage(WidgetTester tester, List<String> names, {String? startId, double height = 500}) async {
      tester.view
        ..physicalSize = Size(1280, height)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SectionColumn(
            startId: startId,
            sections: [
              for (final name in names)
                Section(
                  id: name,
                  height: 160,
                  isAttached: name.startsWith('+'),
                  canFocus: !name.startsWith('-'),
                  builder: (node, {required isAutofocused}) => name.startsWith('-')
                      ? Text(name)
                      : Focus(
                          focusNode: node,
                          autofocus: isAutofocused,
                          child: ListenableBuilder(
                            listenable: node,
                            builder: (_, _) => Text(node.hasFocus ? name.toUpperCase() : name),
                          ),
                        ),
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('starts where told, and keeps sections that belong together in view', (tester) async {
      await showPage(tester, ['title', '+buttons', '+tracks', 'row', 'other'], startId: '+buttons');
      expect(highlighted(tester), '+BUTTONS');

      await press(tester, [down]);
      expect((highlighted(tester), tester.getTopLeft(find.text('title')).dy), ('+TRACKS', 0));

      await press(tester, [down]);
      expect((highlighted(tester), tester.getTopLeft(find.text('ROW')).dy), ('ROW', 0));

      await press(tester, [up]);
      expect((highlighted(tester), tester.getTopLeft(find.text('title')).dy), ('+TRACKS', 0));
    });

    testWidgets('shows the section with the remote where not all that belong together fit', (tester) async {
      await showPage(tester, ['title', '+buttons', '+tracks', 'row'], startId: '+buttons', height: 400);

      await press(tester, [down]);
      expect((highlighted(tester), tester.getTopLeft(find.text('+TRACKS')).dy), ('+TRACKS', 400 - 160));

      await press(tester, [up]);
      expect((highlighted(tester), tester.getTopLeft(find.text('title')).dy), ('+BUTTONS', 0));
    });

    testWidgets('passes over what has nothing for the remote', (tester) async {
      await showPage(tester, ['-title', 'a', '-text', 'b', '-end'], startId: 'a');

      await press(tester, [up]);
      expect(highlighted(tester), 'A');
      await press(tester, [down]);
      expect(highlighted(tester), 'B');
      await press(tester, [down]);
      expect(highlighted(tester), 'B');
    });

    testWidgets('sends the remote back up when all below is gone', (tester) async {
      await showPage(tester, ['-title', 'a', 'b']);
      await press(tester, [down]);
      expect(highlighted(tester), 'B');

      await showPage(tester, ['-title', 'a', '-empty']);

      expect(highlighted(tester), 'A');
    });
  });

  group('sections as high as what is in them', () {
    /// Those at the top are as high as told here, and the rows below them 160 each.
    late Map<String, double> top;
    late int count;

    Future<void> showPage(WidgetTester tester, {bool isLazy = true, bool isRow = false}) async {
      tester.view
        ..physicalSize = const Size(400, 500)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Widget named(String name, FocusNode node, {required bool isAutofocused}) => Focus(
        focusNode: node,
        autofocus: isAutofocused,
        child: ListenableBuilder(listenable: node, builder: (_, _) => Text(node.hasFocus ? name.toUpperCase() : name)),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SectionColumn(
            isLazy: isLazy,
            sections: [
              for (final MapEntry(key: name, value: height) in top.entries)
                Section.flowing(
                  id: name,
                  isAttached: name.startsWith('+'),
                  builder: (node, {required isAutofocused}) => Container(
                    height: height,
                    alignment: Alignment.topLeft,
                    child: named(name, node, isAutofocused: isAutofocused),
                  ),
                ),
              for (var index = 0; index < count; index++)
                Section(
                  id: 'row$index',
                  height: 160,
                  isRow: isRow,
                  builder: (node, {required isAutofocused}) => named('row$index', node, isAutofocused: isAutofocused),
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double topOf(WidgetTester tester, String name) => tester.getTopLeft(find.text(name)).dy;

    setUp(() {
      top = {'title': 230, '+buttons': 90};
      count = 20;
    });

    for (final isLazy in [false, true]) {
      testWidgets('come one after the other, ${isLazy ? 'built when needed' : 'built at once'}', (tester) async {
        await showPage(tester, isLazy: isLazy);
        expect((topOf(tester, 'TITLE'), topOf(tester, '+buttons'), topOf(tester, 'row0')), (0, 230, 320));
        expect(find.text('row19', skipOffstage: false), isLazy ? findsNothing : findsOneWidget);

        await press(tester, [down]);
        expect((highlighted(tester), topOf(tester, 'title')), ('+BUTTONS', 0));
        await press(tester, [down]);
        expect((highlighted(tester), topOf(tester, 'ROW0')), ('ROW0', 0));
        await press(tester, [up]);
        expect((highlighted(tester), topOf(tester, 'title')), ('+BUTTONS', 0));
      });
    }

    testWidgets('leave the rows in their place when they change out of sight', (tester) async {
      await showPage(tester);
      await press(tester, [down, down, down]);
      expect((highlighted(tester), topOf(tester, 'ROW1')), ('ROW1', 0));

      top = {'title': 300, '+buttons': 60, '+tracks': 50};
      await showPage(tester);
      expect((highlighted(tester), topOf(tester, 'ROW1')), ('ROW1', 0));

      await press(tester, [up, up]);
      expect((highlighted(tester), topOf(tester, 'title')), ('+TRACKS', 0));
    });

    testWidgets('leave the rows in sight when they get lower than how far someone has scrolled', (tester) async {
      await showPage(tester);
      await tester.drag(find.text('TITLE'), const Offset(0, -200), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(topOf(tester, 'row0'), inInclusiveRange(100, 200));

      top = {'title': 20};
      await showPage(tester);
      expect(topOf(tester, 'row0'), 0);

      top = {'title': 230};
      await showPage(tester);
      expect(topOf(tester, 'row0'), 0);
    });

    testWidgets('leave the list exactly where it is while nothing changes', (tester) async {
      // Sums of such numbers are rounded.
      top = {'title': 1000 / 9};
      await showPage(tester);
      final position = tester.stateList<ScrollableState>(find.byType(Scrollable)).first.position;

      for (var place = 10 / 7; place < 1000; place += 100 / 7) {
        position.jumpTo(place);
        await tester.pump();
        expect(position.pixels, place);
      }
    });

    testWidgets('push down what is below while they are in sight', (tester) async {
      await showPage(tester);

      top['title'] = 260;
      await showPage(tester);

      expect((topOf(tester, 'TITLE'), topOf(tester, 'row0')), (0, 350));
    });

    testWidgets('one of many rows only comes into sight, with the next one', (tester) async {
      await showPage(tester, isRow: true);
      await press(tester, [down, down]);
      expect((highlighted(tester), topOf(tester, 'ROW0')), ('ROW0', 500 - 320));

      await press(tester, [down, down]);
      expect((highlighted(tester), topOf(tester, 'ROW2')), ('ROW2', 500 - 320));
      await press(tester, [up]);

      expect((highlighted(tester), topOf(tester, 'ROW1')), ('ROW1', 160));
    });
  });

  testWidgets('takes over from what had the remote before it', (tester) async {
    await tester.pumpWidget(
      RemoteArea(focusNode: node, isAutofocused: true, onPress: (_) => false, child: const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);

    await show(tester);

    expect(highlighted(tester), 'A C1');
  });

  testWidgets('does not take the focus unless asked to', (tester) async {
    await show(tester, isAutofocused: false);

    expect(highlighted(tester), isNull);
  });
}
