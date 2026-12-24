import 'package:client/dev/heard_keys.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
