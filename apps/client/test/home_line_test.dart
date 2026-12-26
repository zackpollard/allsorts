import 'dart:ui';

import 'package:client/components/clock.dart';
import 'package:client/components/edges.dart';
import 'package:client/components/shelf_row.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _tablet = Size(820, 1180);
const _lying = Size(1180, 820);

/// The line with the places above a page, where people are near.
void main() {
  final fade = find.byType(FadeUnderTop);

  /// Home with more rows than fit.
  final answers = {
    'GET /UserViews': newPage([
      for (var i = 0; i < 8; i++)
        {'Id': 'films$i', 'Name': 'Films $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
    ]),
  };

  bool isShown(WidgetTester tester) => tester.widget<FadeUnderTop>(fade).isShown;

  for (final screen in [_tablet, _lying]) {
    testWidgets('home on a screen of ${screen.width} goes out under it, up to the top of the screen', (tester) async {
      const above = 24.0;
      final ctx = TestContext(tester, answers);
      await ctx.start(
        phone: screen,
        edges: const EdgeInsets.only(top: above),
      );
      expect(isShown(tester), isFalse);

      await ctx.fingers.pull(const Offset(400, 700), const Offset(400, 300));
      await ctx.settle();
      expect(isShown(tester), isTrue);
      final gradient = tester.getRect(find.descendant(of: fade, matching: find.byType(EdgeFade)));
      expect(gradient.top, 0);
      expect(gradient.bottom, greaterThan(tester.getRect(find.text('Home')).bottom));

      await ctx.fingers.pull(const Offset(400, 300), const Offset(400, 800));
      await ctx.settle();
      expect(isShown(tester), isFalse);
      await ctx.finish();
    });

    testWidgets('a screen reader finds each button and the time by themselves on ${screen.width}', (tester) async {
      final semantics = tester.ensureSemantics();
      final ctx = TestContext(tester, answers);
      await ctx.start(phone: screen);

      final person = find.semantics.byLabel('Switch person').evaluate().single;
      expect(person.rect.width, lessThan(80));
      expect(person.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      final time = tester.widget<Text>(find.descendant(of: find.byType(Clock), matching: find.byType(Text))).data!;
      expect(find.semantics.byLabel(time).evaluate().single.rect.height, lessThan(80));
      semantics.dispose();
      await ctx.finish();
    });

    testWidgets('the row that the keys are on is all below it on a screen of ${screen.width}', (tester) async {
      final ctx = TestContext(tester, answers);
      await ctx.start(phone: screen);

      await ctx.press([down, down, down]);

      final titles = [
        for (final title in find.byType(ShelfTitle).evaluate()) tester.getRect(find.byWidget(title.widget)),
      ];
      final below = tester.getRect(fade).bottom;
      expect(isShown(tester), isTrue);
      expect(titles.map((title) => title.top).where((top) => top >= below).first, closeTo(below, 12));
      await ctx.finish();
    });
  }

  testWidgets('a list that stays below it leaves it alone, and so does a page opened after a scrolled one', (
    tester,
  ) async {
    final ctx = TestContext(tester, {
      ...answers,
      'GET /Items': newPage([for (var i = 0; i < 80; i++) newFilm(i)]),
    });
    await ctx.start(phone: _tablet);
    await ctx.fingers.pull(const Offset(400, 700), const Offset(400, 300));
    await ctx.settle();

    await ctx.fingers.tap(tester.getCenter(find.text('Films 0').hitTestable().first));
    await ctx.settle();
    expect(isShown(tester), isFalse);
    await ctx.fingers.pull(const Offset(400, 700), const Offset(400, 300));
    await ctx.settle();
    expect(isShown(tester), isFalse);
    await ctx.finish();
  });

  testWidgets('there is none in a bar, and none on a TV', (tester) async {
    for (final phone in [const Size(390, 844), null]) {
      final ctx = TestContext(tester, answers);
      await ctx.start(phone: phone);
      expect(fade, findsNothing);
      await ctx.finish();
    }
  });
}
