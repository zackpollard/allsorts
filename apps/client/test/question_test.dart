import 'dart:async';

import 'package:client/components/button_tiles.dart';
import 'package:client/components/dialog.dart';
import 'package:client/components/load_view.dart';
import 'package:client/components/message_panel.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/question.dart';
import 'package:client/components/sheet.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

/// What an iPhone asks when a server does not answer.
const _answers = [('Try again', 1), ('Open the settings', 2), ('Enter another address', 3), ('Cancel', 4)];

/// Those of the question, and none of the page behind it.
final _buttons = find.descendant(of: find.byType(SheetPage), matching: find.byType(BroadButton));

Rect _buttonOf(WidgetTester tester, String answer) =>
    tester.getRect(find.ancestor(of: find.text(answer), matching: find.byType(Pressable)).first);

/// The ground of what stands around [text].
Rect _groundOf(WidgetTester tester, String text) => tester.getRect(
  find
      .ancestor(
        of: find.text(text),
        matching: find.byWidgetPredicate(
          (widget) => switch (widget) {
            ColoredBox(:final color) ||
            DecoratedBox(decoration: BoxDecoration(:final Color color)) => color == Palette.surface,
            _ => false,
          },
        ),
      )
      .first,
);

void main() {
  BuildContext pageOf(WidgetTester tester) => tester.element(find.byType(HomeShell));

  Future<TestContext> begin(
    WidgetTester tester, {
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
  }) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: phone, edges: edges, textScale: textScale);
    return ctx;
  }

  testWidgets('on a phone a question comes from below, with its answers at its foot', (tester) async {
    final ctx = await begin(tester);
    final answer = confirm(pageOf(tester), question: 'Sign out?', yes: 'Sign out', detail: 'Only on this device.');
    await ctx.settle();

    final sheet = _groundOf(tester, 'Sign out?');
    expect((sheet.left, sheet.right, sheet.bottom), (0, 390, 844));
    expect(sheet.height, lessThan(300));
    final [yes, no] = [for (final button in _buttons.evaluate()) tester.getRect(find.byWidget(button.widget))];
    expect((yes.left, no.right, yes.height, yes.width), (16, 374, 52, no.width));
    expect((yes.bottom, no.bottom), (844 - 34 - 12, 844 - 34 - 12));
    expect([for (final button in tester.widgetList<BroadButton>(_buttons)) button.isFocused], [true, false]);
    expectTargets(tester);

    await ctx.fingers.tap(yes.center);
    await ctx.settle();
    expect(await answer, isTrue);
    expect(find.text('Sign out?'), findsNothing);
    await ctx.finish();
  });

  testWidgets('pulled down, left with Back or by a tap beside it, it is answered with no', (tester) async {
    final ctx = await begin(tester);
    Future<void> tapBeside() async {
      await ctx.fingers.tap(const Offset(200, 120));
      await ctx.settleMessages();
    }

    for (final leave in [
      () => ctx.fingers.throwAcross(const Offset(200, 720), const Offset(200, 830)),
      ctx.back,
      tapBeside,
    ]) {
      final answer = confirm(pageOf(tester), question: 'Sure?', yes: 'Yes', detail: 'It cannot be undone.');
      final other = answer.then((isSure) => isSure ? 'yes' : 'no');
      await ctx.settle();

      await leave();
      await ctx.settle();
      expect(await other, 'no');
      expect(find.text('Sure?'), findsNothing);
    }
    await ctx.finish();
  });

  testWidgets('where Back is an answer too, pulling it down is the same one', (tester) async {
    final ctx = await begin(tester);
    final answer = askQuestion(
      pageOf(tester),
      title: 'Still there?',
      answers: const [('Go on', 1), ('Stop', 2)],
      onBack: 3,
    );
    await ctx.settle();

    await ctx.fingers.throwAcross(const Offset(200, 710), const Offset(200, 830));
    await ctx.settle();

    expect(await answer, 3);
    expect(find.text('Still there?'), findsNothing);
    await ctx.finish();
  });

  testWidgets('goes by itself, without an answer, once nobody waits for one any more', (tester) async {
    final ctx = await begin(tester);
    final isOver = Completer<void>();
    final answer = askQuestion(
      pageOf(tester),
      title: 'Play there?',
      answers: const [('Yes', true), ('No', false)],
      until: isOver.future,
    );
    await ctx.settle();

    isOver.complete();
    await ctx.settle();

    expect(await answer, isNull);
    expect(find.text('Play there?'), findsNothing);
    await ctx.finish();
  });

  testWidgets('that was answered before takes nothing else along', (tester) async {
    final ctx = await begin(tester);
    final isOver = Completer<void>();
    final answer = askQuestion(
      pageOf(tester),
      title: 'Play there?',
      answers: const [('Yes', true), ('No', false)],
      until: isOver.future,
    );
    await ctx.settle();
    await ctx.fingers.tap(tester.getCenter(find.text('Yes')));
    await ctx.settle();
    expect(await answer, isTrue);

    final other = confirm(pageOf(tester), question: 'Sure?', yes: 'Yes');
    await ctx.settle();
    isOver.complete();
    await ctx.settle();

    expect(find.text('Sure?'), findsOneWidget);
    await ctx.back();
    expect(await other, isFalse);
    await ctx.finish();
  });

  testWidgets('a long explanation scrolls, and the answers stay in sight', (tester) async {
    final ctx = await begin(tester);
    tell(pageOf(tester), title: 'What is new', detail: List.filled(80, 'A line of what is new.').join('\n')).ignore();
    await ctx.settle();
    final sheet = _groundOf(tester, 'What is new');
    expect(sheet.height, closeTo(844 * 0.9, 0.01));
    final before = tester.getRect(_buttons);
    final text = tester.getTopLeft(find.textContaining('A line')).dy;

    await ctx.fingers.pull(const Offset(200, 600), const Offset(200, 300));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.textContaining('A line')).dy, lessThan(text - 200));
    expect(tester.getRect(_buttons), before);
    await ctx.finish();
  });

  testWidgets('on a phone that lies on its side it is at the side', (tester) async {
    final ctx = await begin(tester, phone: const Size(844, 390), edges: const EdgeInsets.fromLTRB(59, 0, 59, 21));
    confirm(pageOf(tester), question: 'Sign out?', yes: 'Sign out').ignore();
    await ctx.settle();

    expect(_groundOf(tester, 'Sign out?'), const Rect.fromLTRB(844 - 400 - 59, 0, 844, 390));
    expect(tester.getRect(find.text('Sign out').last).bottom, lessThanOrEqualTo(390 - 21));
    await ctx.finish();
  });

  for (final (size, edges, count) in [
    (const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 4),
    (const Size(844, 390), const EdgeInsets.fromLTRB(59, 0, 59, 21), 3),
    (const Size(667, 375), EdgeInsets.zero, 4),
    (const Size(568, 320), EdgeInsets.zero, 4),
    (const Size(700, 1000), EdgeInsets.zero, 4),
  ]) {
    testWidgets('$count answers are all in sight on ${size.width.round()} by ${size.height.round()}', (tester) async {
      final ctx = await begin(tester, phone: size, edges: edges);
      final answers = _answers.sublist(_answers.length - count);
      int? given;
      askQuestion(
        pageOf(tester),
        title: 'Home does not answer',
        detail: 'The app may not look around in this network. Allow it in the settings of this phone.',
        answers: answers,
      ).then((answer) => given = answer).ignore();
      await ctx.settle();

      final screen = edges.deflateRect(Offset.zero & size);
      for (final (label, _) in answers) {
        expect(screen.expandToInclude(_buttonOf(tester, label)), screen, reason: label);
      }
      expect(
        tester.getRect(find.textContaining('The app may')).bottom,
        lessThan(_buttonOf(tester, answers.first.$1).top),
      );
      expectTargets(tester);
      await ctx.fingers.tap(tester.getCenter(find.text('Cancel')));
      await ctx.settle();
      expect(given, 4);
      await ctx.finish();
    });
  }

  testWidgets('across the room the answers stay in one line, and come along with the remote', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    askQuestion(
      pageOf(tester),
      title: 'Home does not answer',
      answers: const [..._answers, ('Look for it at every address there was', 5)],
    ).ignore();
    await ctx.settle();

    expect({for (final (label, _) in _answers) _buttonOf(tester, label).top}, hasLength(1));
    expect(_buttons, findsNothing);
    await ctx.finish();
  });

  for (final size in const [Size(390, 844), Size(360, 640), Size(320, 568), Size(844, 390), Size(667, 375)]) {
    for (final textScale in [1.3, 1.6, 2.0, 2.4, 2.8]) {
      final percent = (textScale * 100).round();
      testWidgets(
        'with texts of $percent % every answer is reached on ${size.width.round()} by ${size.height.round()}',
        (tester) async {
          final ctx = await begin(tester, phone: size, edges: EdgeInsets.zero, textScale: textScale);
          int? given;
          askQuestion(
            pageOf(tester),
            title: 'Home does not answer',
            detail: 'Is it on, and is this device at home?',
            answers: _answers,
          ).then((answer) => given = answer).ignore();
          await ctx.settle();
          expect(tester.getRect(find.text('Home does not answer')).top, greaterThan(0));

          final from = Offset(size.width - 100, size.height * 0.8);
          for (var i = 0; i < 8; i++) {
            await ctx.fingers.pull(from, from - Offset(0, size.height * 0.5));
            await tester.pumpAndSettle();
          }
          expect(tester.getRect(find.text('Cancel')).bottom, lessThan(size.height));
          await ctx.fingers.tap(tester.getCenter(find.text('Cancel')));
          await ctx.settle();
          expect(given, 4);
          await ctx.finish();
        },
      );
    }
  }

  testWidgets('with more room it stands in the middle, with the margins of the page', (tester) async {
    final ctx = await begin(tester, phone: const Size(700, 1000));
    confirm(pageOf(tester), question: 'Sign out?', yes: 'Sign out').ignore();
    await ctx.settle();

    for (final (size, width) in [(const Size(700, 1000), 700 - 2 * 32), (const Size(1180, 820), 820)]) {
      tester.view.physicalSize = size;
      await ctx.settle();

      final ground = _groundOf(tester, 'Sign out?');
      expect(ground.width, width);
      expect(ground.center.dx, size.width / 2);
      expect(ground.center.dy, closeTo(size.height / 2, 30));
      expect(_buttons, findsNothing);
    }
    await ctx.finish();
  });

  testWidgets('what went wrong has all the width of a panel, and keeps clear of the sides of a small page', (
    tester,
  ) async {
    final message = List.filled(20, 'It went wrong.').join(' ');
    double widthOf() => tester.getSize(find.text(message)).width;
    final ctx = TestContext(tester, const {});
    await ctx.start();
    showPanel<void>(
      pageOf(tester),
      title: 'Subtitles',
      builder: (_) => ErrorPanel(message: message, onRetry: () {}),
    ).ignore();
    await ctx.settle();
    expect(widthOf(), 460 - 2 * 24);
    await ctx.finish();

    for (final (size, width) in const [
      (Size(844, 390), 400.0 - 2 * 16),
      (Size(700, 1000), 460.0 - 2 * 24),
      (Size(390, 844), 390.0 - 2 * 8 - 2 * 16),
    ]) {
      final ctx = await begin(tester, phone: size, edges: EdgeInsets.zero);
      showPanel<void>(
        pageOf(tester),
        title: 'Subtitles',
        builder: (_) => ErrorPanel(message: message, onRetry: () {}),
      ).ignore();
      await ctx.settle();
      expect(widthOf(), width, reason: '$size');
      await ctx.finish();
    }
  });

  testWidgets('a sheet is no higher than a message in it, and has room for what can be done', (tester) async {
    final ctx = await begin(tester);
    for (final message in [
      const MessagePanel(message: 'Nothing here'),
      ErrorPanel(message: 'Nothing here', onRetry: () {}),
    ]) {
      showPanel<void>(pageOf(tester), title: 'Subtitles', builder: (_) => message).ignore();
      await ctx.settle();

      final sheet = _groundOf(tester, 'Nothing here');
      expect(sheet.bottom, 844);
      expect(sheet.height, lessThan(360));
      if (message is ErrorPanel) {
        expect(tester.getRect(_buttons).bottom, lessThanOrEqualTo(844 - 34));
      }
      await ctx.back();
      await ctx.settle();
    }
    await ctx.finish();
  });
}
