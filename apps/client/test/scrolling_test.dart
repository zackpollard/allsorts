import 'package:client/components/item_card.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/components/row_ends.dart';
import 'package:client/icons.dart';
import 'package:client/scope.dart';
import 'package:client/screens/home_view.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'home_rows_test.dart' show newLibraries;
import 'home_view_test.dart' show highlighted;
import 'test_mouse.dart';

const _window = Size(1280, 800);

void main() {
  Finder card(String name) => find.byWidgetPredicate((widget) => widget is ItemCard && widget.item.name == name);

  ScrollPosition positionOf(WidgetTester tester, Finder inside, Axis axis) =>
      Scrollable.of(tester.element(inside.first), axis: axis).position;

  Future<TestContext> openLibrary(WidgetTester tester, {Size? window = _window}) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: window);
    await ctx.press([up, right, select]);
    return ctx;
  }

  group('a row that is longer than the screen', () {
    final before = find.byIcon(AppIcons.arrowLeft);
    final after = find.byIcon(AppIcons.arrowRight);

    /// The first row with twelve films in it.
    Finder inRow() => card('Film 2').hitTestable();

    testWidgets('has arrows where it goes on, while the mouse is over it', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: _window);
      final mouse = TestMouse(ctx);
      expect(after, findsNothing);

      await mouse.pointAt(inRow());
      expect(before, findsNothing);
      expect(after, findsOneWidget);
      expect(tester.getRect(after).left, greaterThan(_window.width - 56));

      final row = positionOf(tester, inRow(), Axis.horizontal);
      await mouse.click(after);
      expect(row.pixels, greaterThan(500));
      expect(before, findsOneWidget);
      // The next press of a key goes on from here.
      expect(tester.getRect(card(highlighted(tester)!)).left, inInclusiveRange(-10, _window.width));

      while (after.evaluate().isNotEmpty) {
        await mouse.click(after);
      }
      expect(row.pixels, row.maxScrollExtent);
      await mouse.moveTo(const Offset(640, 20));
      expect(before, findsNothing);
      await ctx.finish();
    });

    testWidgets('has them beside the camera of a phone that lies on its side', (tester) async {
      const phone = Size(844, 390);
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: phone, edges: const EdgeInsets.symmetric(horizontal: 59));
      await ctx.press([down]);
      final mouse = TestMouse(ctx);

      await mouse.pointAt(inRow());
      expect(tester.getRect(after).right, lessThan(phone.width - 59));
      await mouse.click(after);
      expect(tester.getRect(before).left, greaterThan(59));
      await ctx.finish();
    });

    testWidgets('builds no other card for that', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(window: _window);
      final mouse = TestMouse(ctx);
      await mouse.pointAt(inRow());

      final built = await countBuilt<PictureCard>(() => mouse.moveTo(tester.getCenter(after)));

      expect(built, 0);
      await ctx.finish();
    });

    testWidgets('has them the other way round where people read from the right', (tester) async {
      final ctx = TestContext(tester, const {});
      ctx.platform.isNear = true;
      await tester.pumpWidget(
        ServicesScope(
          services: ctx.services,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: RowEnds(
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [for (var i = 0; i < 20; i++) SizedBox(width: 100, child: Text('$i'))],
              ),
            ),
          ),
        ),
      );
      final mouse = TestMouse(ctx);
      await mouse.moveTo(const Offset(400, 300));
      expect(after, findsNothing);

      await mouse.click(before);

      expect(tester.getRect(before).left, lessThan(50));
      expect(tester.getRect(after).right, greaterThan(750));
      expect(positionOf(tester, find.text('9'), Axis.horizontal).pixels, 640);
      await ctx.finish();
    });

    testWidgets('has none on a TV', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start();
      final mouse = TestMouse(ctx);
      await mouse.pointAt(card('Film 2').first);

      expect(after, findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('the wheel turns the bar at the top, which has no page around it', (tester) async {
    final ctx = TestContext(tester, newLibraries(20));
    await ctx.start(window: _window);
    final mouse = TestMouse(ctx);
    final tab = find.text('Library 3').hitTestable();
    final bar = positionOf(tester, tab, Axis.horizontal);
    await mouse.pointAt(tab);

    await mouse.scroll(300);

    expect(bar.pixels, 300);
    expect(find.byType(HomeView), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the wheel moves the page also from where there is no list', (tester) async {
    final ctx = TestContext(tester, newLibraries(12));
    await ctx.start(window: _window);
    final mouse = TestMouse(ctx);
    // What is said about the title is above the rows.
    await mouse.moveTo(const Offset(640, 200));

    await mouse.scroll(500);

    expect(positionOf(tester, find.byType(ItemCard).hitTestable(), Axis.vertical).pixels, 500);
    await ctx.finish();
  });

  testWidgets('a list has a bar at a desk, and the highlight comes along with it', (tester) async {
    final ctx = await openLibrary(tester);
    final bar = find.byType(RawScrollbar);
    expect(bar, findsOneWidget);
    final list = positionOf(tester, find.byType(ItemCard), Axis.vertical);
    final before = highlighted(tester);

    final edge = tester.getTopRight(bar);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: edge + const Offset(-8, 20));
    await mouse.moveTo(edge + const Offset(-8, 22));
    await ctx.settle();
    await mouse.down(edge + const Offset(-8, 22));
    for (var i = 0; i < 10; i++) {
      await mouse.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    await mouse.up();
    await ctx.settle();

    expect(list.pixels, greaterThan(500));
    expect(highlighted(tester), isNot(before));
    expect(tester.getRect(card(highlighted(tester)!)).top, inInclusiveRange(0, _window.height));
    await mouse.removePointer();
    await ctx.finish();
  });

  testWidgets('a list has none on a TV', (tester) async {
    final ctx = await openLibrary(tester, window: null);

    expect(find.byType(RawScrollbar), findsNothing);
    await ctx.finish();
  });

  for (final (name, phone, isStretched) in const [
    ('in a hand gives way at its ends, as elsewhere on such a device', Size(390, 844), true),
    ('across the room lights up there', null, false),
  ]) {
    testWidgets('a list $name', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: phone);

      expect(find.byType(StretchingOverscrollIndicator), isStretched ? findsWidgets : findsNothing);
      expect(find.byType(GlowingOverscrollIndicator), isStretched ? findsNothing : findsWidgets);
      await ctx.finish();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
