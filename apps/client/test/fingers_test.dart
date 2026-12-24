import 'package:client/components/pressable.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';

/// Gestures that end as they should, and targets that are measured where presses go, since tests of pages trust both.
void main() {
  Future<void> show(WidgetTester tester, Widget child) =>
      tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: child));

  group('fingers', () {
    testWidgets('a tap and holding are two things', (tester) async {
      final done = <String>[];
      await show(
        tester,
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => done.add('tap'),
          onLongPress: () => done.add('hold'),
          child: const SizedBox.expand(),
        ),
      );
      final fingers = Fingers(tester);

      await fingers.tap(const Offset(200, 200));
      expect(done, ['tap']);

      await fingers.hold(const Offset(200, 200));
      expect(done, ['tap', 'hold']);
    });

    testWidgets('a pulled list rests where it was let go, and a thrown one goes on', (tester) async {
      final list = ScrollController();
      addTearDown(list.dispose);
      await show(tester, ListView.builder(controller: list, itemExtent: 100, itemBuilder: (_, _) => const SizedBox()));
      final fingers = Fingers(tester);

      await fingers.pull(const Offset(200, 500), const Offset(200, 200));
      final pulled = list.offset;
      await tester.pumpAndSettle();
      expect(pulled, inInclusiveRange(250, 300));
      expect(list.offset, pulled);

      await fingers.throwAcross(const Offset(200, 500), const Offset(200, 200));
      final thrown = list.offset;
      await tester.pumpAndSettle();
      expect(list.offset, greaterThan(thrown + 300));
    });

    testWidgets('two fingers make something larger and smaller', (tester) async {
      var scale = 1.0;
      await show(
        tester,
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleUpdate: (details) => scale = details.scale,
          child: const SizedBox.expand(),
        ),
      );
      final fingers = Fingers(tester);

      await fingers.pinch(const Offset(400, 300), scale: 2);
      expect(scale, greaterThan(1.3));

      await fingers.pinch(const Offset(400, 300), scale: 0.5);
      expect(scale, lessThan(0.8));
    });
  });

  group('targets', () {
    Widget button(Size size, {String name = '', VoidCallback? onPress}) => Pressable(
      onPress: onPress ?? () {},
      child: SizedBox.fromSize(size: size, child: Text(name)),
    );

    testWidgets('of 48 each way are fine', (tester) async {
      await show(tester, Center(child: button(const Size(48, 48))));

      expectTargets(tester);
    });

    testWidgets('that are lower or narrower are named', (tester) async {
      await show(
        tester,
        Column(
          children: [
            button(const Size(200, 40), name: 'Too low'),
            button(const Size(30, 60), name: 'N'),
            button(const Size(200, 60), name: 'Fine'),
          ],
        ),
      );

      expect(
        () => expectTargets(tester),
        throwsA(
          isA<TestFailure>().having(
            (failure) => failure.message,
            'message',
            allOf(matches(RegExp(r'Too low: \d+ x 40 ')), contains('N: 30 x 60 '), isNot(contains('Fine'))),
          ),
        ),
      );
      expectTargets(tester, except: find.byWidgetPredicate((widget) => widget is Pressable));
    });

    testWidgets('count only as far as nothing lies over them', (tester) async {
      await show(
        tester,
        Stack(
          children: [
            button(const Size(100, 60), name: 'Half covered'),
            Positioned(
              top: 40,
              child: GestureDetector(behavior: HitTestBehavior.opaque, child: const SizedBox(width: 100, height: 20)),
            ),
          ],
        ),
      );

      expect(() => expectTargets(tester), throwsA(isA<TestFailure>()));
    });

    testWidgets('do not count behind a menu, cut off at the end of a list, or with nothing to press', (tester) async {
      await show(
        tester,
        Stack(
          children: [
            ListView(
              children: [
                const SizedBox(height: 580),
                button(const Size(200, 40), name: 'Cut off'),
              ],
            ),
            Positioned(top: 200, child: button(const Size(20, 20), name: 'Behind')),
            const Positioned(top: 300, child: Pressable(onPress: null, child: SizedBox(width: 20, height: 20))),
            Positioned(top: 100, height: 180, left: 0, width: 300, child: button(const Size(300, 180), name: 'Menu')),
          ],
        ),
      );

      expectTargets(tester);
    });
  });
}
