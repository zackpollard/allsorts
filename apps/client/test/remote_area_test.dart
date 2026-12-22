import 'package:client/input/remote.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> pumpArea(WidgetTester tester, List<String> typed) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RemoteArea(isAutofocused: true, onPress: (_) => false, onNumber: typed.add, child: const SizedBox()),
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
}
