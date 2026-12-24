import 'package:client/app.dart';
import 'package:client/components/desk_field.dart';
import 'package:client/screens/home_shell.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _phone = Size(402, 874);

/// The keyboard of a phone, which also covers the bar at the bottom.
const _bars = FakeViewPadding(top: 62, bottom: 34);
const _keyboard = FakeViewPadding(bottom: 336);

void main() {
  group('the keyboard of a phone', () {
    Future<TestContext> type(WidgetTester tester, {required Alignment at}) async {
      final ctx = TestContext(tester, const {});
      tester.view.viewPadding = _bars;
      await ctx.start(window: _phone);
      Navigator.of(tester.element(find.byType(HomeShell))).push(screenRoute<void>(_Form(at: at))).ignore();
      await ctx.settle();
      return ctx;
    }

    testWidgets('moves the page up as far as it would hide what is typed', (tester) async {
      final ctx = await type(tester, at: Alignment.bottomCenter);
      final before = tester.getRect(find.byType(EditableText));

      tester.view.viewInsets = _keyboard;
      await ctx.settle();

      final after = tester.getRect(find.byType(EditableText));
      expect(after.bottom, inExclusiveRange(_phone.height - 336 - 40, _phone.height - 336));
      expect(after.size, before.size);

      tester.view.viewInsets = FakeViewPadding.zero;
      await ctx.settle();
      expect(tester.getRect(find.byType(EditableText)), before);
      await ctx.finish();
    });

    testWidgets('leaves a page alone where nothing is hidden', (tester) async {
      final ctx = await type(tester, at: Alignment.topCenter);
      final before = tester.getRect(find.byType(EditableText));

      tester.view.viewInsets = _keyboard;
      await ctx.settle();

      expect(tester.getRect(find.byType(EditableText)), before);
      await ctx.finish();
    });
  });
}

class _Form extends StatelessWidget {
  const _Form({required this.at});

  final Alignment at;

  @override
  Widget build(BuildContext context) => Align(
    alignment: at,
    child: DeskField(controller: TextEditingController(), label: 'Name'),
  );
}
