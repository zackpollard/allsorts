import 'package:client/input/remote.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpArea(WidgetTester tester, List<String> typed, {bool isText = false}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RemoteArea(
        isAutofocused: true,
        onPress: (_) => false,
        onNumber: isText ? null : typed.add,
        onCharacter: isText ? typed.add : null,
        child: const SizedBox(),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('a number is typed with either row of digits, and any dash', (tester) async {
    final typed = <String>[];
    await pumpArea(tester, typed);

    for (final key in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.numpad0,
      LogicalKeyboardKey.period,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.minus,
    ]) {
      await tester.sendKeyEvent(key);
    }

    expect(typed, ['1', '0', '-', '2', '-']);
  });

  testWidgets('a digit that is held down counts once', (tester) async {
    final typed = <String>[];
    await pumpArea(tester, typed);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.digit7);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.digit7);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.digit7);

    expect(typed, ['7']);
  });

  testWidgets('types with the digits of a remote that sends no characters', (tester) async {
    final typed = <String>[];
    await pumpArea(tester, typed, isText: true);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit7, character: '');
    await tester.sendKeyEvent(LogicalKeyboardKey.numpad0, character: '');

    expect(typed, ['7', '0']);
  });

  testWidgets('keys that skip do what those for winding do', (tester) async {
    final pressed = <RemoteKey>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RemoteArea(
          isAutofocused: true,
          onPress: (press) {
            pressed.add(press.key);
            return true;
          },
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pump();

    // Flutter's test tools know no place on a keyboard for them.
    const place = PhysicalKeyboardKey.f24;
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaSkipForward, physicalKey: place);
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaSkipBackward, physicalKey: place);

    expect(pressed, [RemoteKey.forward, RemoteKey.rewind]);
  });

  testWidgets('the menu key is what holding select is', (tester) async {
    final pressed = <String>[];
    Future<void> pumpHold({VoidCallback? onHold}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RemoteArea(
            isAutofocused: true,
            onPress: (press) {
              pressed.add(press.key.name);
              return true;
            },
            onHold: onHold,
            child: const SizedBox(),
          ),
        ),
      );
      await tester.pump();
    }

    await pumpHold(onHold: () => pressed.add('hold'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.contextMenu);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
    expect(pressed, ['hold']);

    await pumpHold();
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu), isFalse);
    expect(pressed, ['hold']);
  });
}
