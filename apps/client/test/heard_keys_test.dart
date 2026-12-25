import 'package:client/components/desk_text.dart';
import 'package:client/dev/heard_keys.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bare_app.dart';

void main() {
  KeyEvent press(LogicalKeyboardKey key) =>
      KeyDownEvent(physicalKey: PhysicalKeyboardKey(key.keyId), logicalKey: key, timeStamp: Duration.zero);

  test('tells each key once, and only since it was last asked', () {
    final heard = HeardKeys();

    for (final key in [LogicalKeyboardKey.guide, LogicalKeyboardKey.digit7, LogicalKeyboardKey.guide]) {
      expect(heard.onKey(press(key)), isFalse);
    }
    heard.onKey(
      const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.keyA,
        logicalKey: LogicalKeyboardKey.keyA,
        timeStamp: Duration.zero,
      ),
    );

    expect(heard.take(), ['Guide', '7']);
    expect(heard.take(), isEmpty);
  });

  test('leaves out what the bridge presses, and nothing after that', () {
    final heard = HeardKeys();

    heard.ignore(() => heard.onKey(press(LogicalKeyboardKey.arrowRight)));
    expect(() => heard.ignore(() => throw StateError('no')), throwsStateError);
    heard.onKey(press(LogicalKeyboardKey.select));

    expect(heard.take(), ['Select']);
  });

  test('gives the number of a key that has no name', () {
    final heard = HeardKeys()..onKey(press(const LogicalKeyboardKey(LogicalKeyboardKey.androidPlane + 293)));

    expect(heard.take(), ['0x1100000125']);
  });

  test('tells at once when somebody uses it, and not when the bridge does', () {
    final used = <String>[];
    final heard = HeardKeys(onUse: used.add);

    heard
      ..onKey(press(LogicalKeyboardKey.select))
      ..onPointer(const PointerDownEvent())
      ..onPointer(const PointerMoveEvent())
      ..onPointer(const PointerHoverEvent())
      ..ignore(
        () => heard
          ..onKey(press(LogicalKeyboardKey.select))
          ..onPointer(const PointerDownEvent()),
      );

    expect(used, ['pressed Select', 'touched the screen']);
  });

  testWidgets('tells of what comes from the keyboard of the system, and not of other changes to a text', (
    tester,
  ) async {
    final used = <String>[];
    final heard = HeardKeys(onUse: used.add);
    final [first, second] = [FocusNode(), FocusNode()];
    final [name, place] = [TextEditingController(text: 'as it was'), TextEditingController()];
    for (final kept in <ChangeNotifier>[first, second, name, place]) {
      addTearDown(kept.dispose);
    }
    FocusManager.instance.addListener(heard.onFocus);
    addTearDown(() => FocusManager.instance.removeListener(heard.onFocus));
    await tester.pumpWidget(
      newBareApp(
        Column(
          children: [
            DeskText(controller: name, label: 'Name', focusNode: first, isAutofocused: false),
            DeskText(controller: place, label: 'Place', focusNode: second, isAutofocused: false),
          ],
        ),
      ),
    );

    first.requestFocus();
    await tester.pump();
    heard.ignore(() => DeskText.fill('ab'));
    name.selection = const TextSelection.collapsed(offset: 0);
    second.requestFocus();
    await tester.pump();
    name.text = 'chosen from a list';
    await tester.pump();
    expect(used, isEmpty);

    tester.testTextInput.updateEditingValue(const TextEditingValue(text: 'c'));
    await tester.pump();
    expect(used, ['typed something']);

    await tester.pumpWidget(const SizedBox());
  });
}
