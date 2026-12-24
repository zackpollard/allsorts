import 'dart:async';

import 'package:client/components/desk_text.dart';
import 'package:client/components/edit_menu.dart';
import 'package:client/components/markable.dart';
import 'package:client/components/question.dart';
import 'package:client/components/reading_page.dart';
import 'package:client/scope.dart';
import 'package:client/screens/form_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'test_clipboard.dart';
import 'test_mouse.dart';

const _desks = TargetPlatformVariant({TargetPlatform.linux, TargetPlatform.macOS, TargetPlatform.windows});

const _story = [
  Text('Once upon a time'),
  FactList(facts: [(label: 'Year', value: '1999'), (label: 'Studio', value: 'North')]),
];

LogicalKeyboardKey get _command =>
    defaultTargetPlatform == TargetPlatform.macOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;

Future<void> _copy(TestContext ctx) => ctx.chord(_command, LogicalKeyboardKey.keyC);

Future<TestContext> _open(
  WidgetTester tester, {
  void Function(BuildContext context) open = _openStory,
  Size? window = const Size(1280, 800),
}) async {
  final ctx = TestContext(tester, const {'GET /Users/Me': <String, Object?>{}});
  await ctx.start(window: window);
  open(tester.element(find.byType(HomeShell)));
  await ctx.settle();
  return ctx;
}

void _openStory(BuildContext context) => openReadingPage(context, title: 'Story', children: _story);

void main() {
  testWidgets('is marked with the mouse, and copied with a key', variant: _desks, (tester) async {
    final readClipboard = putOnClipboard(tester);
    final ctx = await _open(tester);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(tester.getTopLeft(find.text('Once upon a time')) + const Offset(3, 10));
    expect(mouse.cursor, SystemMouseCursors.text);

    await mouse.press(times: 2);
    await _copy(ctx);
    expect(readClipboard(), 'Once');

    final hand = await mouse.hold(tester.getTopLeft(find.text('Once upon a time')) + const Offset(1, 10));
    await hand.moveTo(tester.getTopLeft(find.text('1999')) + const Offset(1, 10));
    await hand.moveTo(tester.getBottomRight(find.text('North')) - const Offset(1, 8));
    await hand.release();
    await _copy(ctx);

    expect(readClipboard(), 'Once upon a time\nYear: 1999\nStudio: North');
    await ctx.finish();
  });

  testWidgets('is copied with the other button of the mouse', variant: _desks, (tester) async {
    final readClipboard = putOnClipboard(tester);
    final ctx = await _open(tester);
    final mouse = TestMouse(ctx);
    final word = tester.getTopLeft(find.text('Once upon a time')) + const Offset(9, 10);

    await mouse.moveTo(word);
    await mouse.press(button: kSecondaryButton);
    await mouse.click(find.text('Select all'));
    expect(find.byType(EditMenu), findsNothing);
    await mouse.moveTo(word);
    await mouse.press(button: kSecondaryButton);
    await ctx.shoot('marked');
    await mouse.click(find.text('Copy'));

    expect(find.byType(EditMenu), findsNothing);
    expect(readClipboard(), 'Story\nOnce upon a time\nYear: 1999\nStudio: North');
    await ctx.finish();
  });

  testWidgets('is marked to its end, however long it is', (tester) async {
    final readClipboard = putOnClipboard(tester);
    final lines = [for (var i = 1; i <= 100; i++) 'Line $i'];
    final ctx = await _open(
      tester,
      open: (context) => openReadingPage(context, title: 'Story', children: [for (final line in lines) Text(line)]),
    );
    final page = tester.state<ScrollableState>(find.byType(Scrollable).last).position;
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.text('Line 3'));
    await mouse.scroll(2000);

    await mouse.press(button: kSecondaryButton);
    await mouse.click(find.text('Select all'));
    await _copy(ctx);

    expect(readClipboard(), ['Story', ...lines].join('\n'));
    expect(page.pixels, 2000);
    await ctx.finish();
  });

  testWidgets('leaves the keys to the page', (tester) async {
    final ctx = await _open(
      tester,
      open: (context) =>
          openReadingPage(context, title: 'Story', children: const [Text('Once'), SizedBox(height: 5000)]),
    );
    await TestMouse(ctx).click(find.text('Once'));

    await ctx.press([down]);

    expect(tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels, greaterThan(0));
    await ctx.finish();
  });

  testWidgets('leaves the bar of the page to be dragged', (tester) async {
    final ctx = await _open(
      tester,
      open: (context) =>
          openReadingPage(context, title: 'Story', children: [for (var i = 0; i < 60; i++) Text('Line $i')]),
    );
    final mouse = TestMouse(ctx);
    final page = tester.getRect(find.byType(Markable));
    await mouse.moveTo(page.topRight + const Offset(-8, 20));
    await mouse.scroll(53);

    final hand = await mouse.hold(page.topRight + const Offset(-8, 20));
    await hand.moveTo(page.topRight + const Offset(-8, 120));
    await hand.moveTo(page.topRight + const Offset(-8, 300));
    await hand.release();

    expect(tester.state<ScrollableState>(find.byType(Scrollable).last).position.pixels, greaterThan(300));
    expect(ctx.services.hands!.marked.value, isNull);
    await ctx.finish();
  });

  testWidgets('lets go of what is marked with a click elsewhere', (tester) async {
    final ctx = await _open(tester);
    final mouse = TestMouse(ctx);
    await mouse.moveTo(tester.getTopLeft(find.text('Story')) + const Offset(3, 10));
    await mouse.press(times: 2);
    expect(ctx.services.hands!.marked.value?.text, 'Story');

    await mouse.moveTo(const Offset(20, 700));
    await mouse.press();

    expect(ctx.services.hands!.marked.value, isNull);
    await ctx.finish();
  });

  testWidgets('lets go of what is marked when another page comes', (tester) async {
    final readClipboard = putOnClipboard(tester, 'before');
    final ctx = await _open(
      tester,
      open: (context) => unawaited(askQuestion(context, title: 'Really?', answers: const [('Yes', 1), ('No', 2)])),
    );
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.text('Really?'));
    await mouse.press(times: 2);
    expect(ctx.services.hands!.marked.value?.text, startsWith('Really'));

    await ctx.press([enterKey]);
    expect(find.text('Really?'), findsNothing);
    expect(ctx.services.hands!.marked.value, isNull);
    await _copy(ctx);

    expect(readClipboard(), 'before');
    await ctx.finish();
  });

  testWidgets('is copied while a field has the cursor, until someone types on', (tester) async {
    final readClipboard = putOnClipboard(tester);
    final ctx = await _open(
      tester,
      open: (context) => unawaited(
        fillIn(
          context,
          title: 'Name',
          lines: const [FormLine(label: 'Name')],
          check: (_) async => const FormProblem('Taken'),
        ),
      ),
    );
    await ctx.type('films');
    await ctx.press([enterKey]);
    final mouse = TestMouse(ctx);
    await mouse.pointAt(find.text('Taken'));
    await mouse.press(times: 2);

    await _copy(ctx);
    expect(readClipboard(), 'Taken');
    expect(DeskText.inUse, isNotNull);
    await ctx.chord(_command, LogicalKeyboardKey.keyA);
    await _copy(ctx);

    expect(readClipboard(), 'films');
    await ctx.finish();
  });

  testWidgets('is only text where nothing can open over it', (tester) async {
    final ctx = await _open(tester);

    await tester.pumpWidget(
      ServicesScope(
        services: ctx.services,
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Markable(child: Text('Broken')),
        ),
      ),
    );

    expect(find.text('Broken'), findsOneWidget);
    expect(find.byType(SelectableRegion), findsNothing);
    await ctx.finish();
  });

  testWidgets('is only text on a TV', (tester) async {
    final ctx = await _open(tester, window: null);

    expect(find.text('Once upon a time'), findsOneWidget);
    expect(find.byType(SelectableRegion), findsNothing);
    expect(find.byType(SelectionContainer), findsNothing);
    await ctx.finish();
  });
}
