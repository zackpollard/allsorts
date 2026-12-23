import 'package:client/components/desk_text.dart';
import 'package:client/platform/shared/computer.dart';
import 'package:client/platform/windows/input_methods.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('input methods work only where words are typed', (tester) async {
    final told = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(Computer.channel, (call) async => told.add((call.method, call.arguments)));
    addTearDown(() => messenger.setMockMethodCallHandler(Computer.channel, null));
    final [name, password, elsewhere] = [FocusNode(), FocusNode(), FocusNode()];
    for (final node in [name, password, elsewhere]) {
      addTearDown(node.dispose);
    }
    final text = TextEditingController();
    addTearDown(text.dispose);

    InputMethods().follow();
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(settings, builder) =>
            PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
        home: Column(
          children: [
            DeskText(controller: text, label: 'Name', focusNode: name, isAutofocused: false),
            DeskText(controller: text, label: 'Password', focusNode: password, isAutofocused: false, isPrivate: true),
            Focus(focusNode: elsewhere, child: const SizedBox()),
          ],
        ),
      ),
    );
    for (final node in [elsewhere, name, password, name, elsewhere]) {
      node.requestFocus();
      await tester.pump();
    }

    expect(told, [
      for (final isOn in [false, true, false, true, false]) ('allowInputMethods', isOn),
    ]);
  });
}
