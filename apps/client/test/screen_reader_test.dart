import 'package:client/components/button_row.dart';
import 'package:client/dev/screen_reader.dart';
import 'package:client/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

Future<void> _show(WidgetTester tester, List<Widget> children) => tester.pumpWidget(
  MediaQuery.fromView(
    view: tester.view,
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(children: children),
    ),
  ),
);

void main() {
  Future<List<String>> read(WidgetTester tester, List<Widget> children) async {
    await _show(tester, children);
    return readTexts(tester.element(find.byType(Stack)));
  }

  group('texts of the screen', () {
    testWidgets('are read from top to bottom, also those in several styles', (tester) async {
      final texts = await read(tester, const [
        Text('Play'),
        Text.rich(
          TextSpan(
            text: 'Ends at ',
            children: [TextSpan(text: '8:01')],
          ),
        ),
      ]);

      expect(texts, ['Play', 'Ends at 8:01']);
    });

    testWidgets('leave out what nobody can see', (tester) async {
      final texts = await read(tester, const [
        Offstage(child: Text('Page below')),
        Opacity(opacity: 0, child: Text('Faded')),
        Positioned(left: -500, child: Text('Beside')),
        Text(' '),
        Icon(AppIcons.look),
        Text('In sight'),
      ]);

      expect(texts, ['In sight']);
    });
  });

  testWidgets('the highlight is one button of its row, by its name when it is only a symbol', (tester) async {
    await _show(tester, [
      ButtonRow(
        isAutofocused: true,
        actions: [
          RowAction(label: 'Play', onSelect: () {}),
          RowAction(label: 'More', icon: AppIcons.look, isIconOnly: true, onSelect: () {}),
        ],
      ),
    ]);
    List<String> read() => readHighlight(FocusManager.instance.primaryFocus!.context!);
    expect(read(), ['Play']);

    await tester.sendKeyEvent(right);
    await tester.pumpAndSettle();

    expect(read(), ['More']);
  });
}
