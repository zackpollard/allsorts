import 'package:client/components/pressable.dart';
import 'package:client/input/hands.dart';
import 'package:client/input/reach.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/player/hand_controls.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';
import 'home_rows_test.dart' show newLibraries;

/// Something to press, as [Pressable] makes them.
typedef _Thing = ({String name, Rect place, bool isWide});

const _small = (name: 'small', place: Rect.fromLTWH(100, 100, 20, 60), isWide: true);

void main() {
  late Hands hands;
  late List<String> pressed;

  Future<void> show(WidgetTester tester, List<_Thing> things, {double scale = 1, Widget? above}) async {
    hands = Hands(inHand);
    pressed = [];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.topLeft,
          child: Reach(
            hands: hands,
            child: Stack(
              children: [
                for (final (:name, :place, :isWide) in things)
                  Positioned.fromRect(
                    rect: place,
                    child: Reachable(
                      hands: hands,
                      isWide: isWide,
                      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => pressed.add(name)),
                    ),
                  ),
                ?above,
              ],
            ),
          ),
        ),
      ),
    );
  }

  group('a finger beside something small', () {
    // It is 20 wide, so 14 are missing on each side. Up and down it has enough.
    for (final (press, isHit) in const [
      (Offset(110, 130), true),
      (Offset(87, 130), true),
      (Offset(133, 130), true),
      (Offset(85, 130), false),
      (Offset(135, 130), false),
      (Offset(110, 98), false),
      (Offset(110, 162), false),
    ]) {
      testWidgets('at $press ${isHit ? 'presses it' : 'has missed it'}', (tester) async {
        await show(tester, const [_small]);
        await tester.tapAt(press);
        expect(pressed, [if (isHit) 'small']);
      });
    }

    testWidgets('presses the closest one', (tester) async {
      await show(tester, const [_small, (name: 'other', place: Rect.fromLTWH(130, 100, 20, 60), isWide: true)]);
      await tester.tapAt(const Offset(123, 130));
      await tester.tapAt(const Offset(127, 130));
      expect(pressed, ['small', 'other']);
    });

    testWidgets('presses what it is on, however close the other is', (tester) async {
      for (final isWide in [true, false]) {
        await show(tester, [_small, (name: 'large', place: const Rect.fromLTWH(120, 0, 300, 300), isWide: isWide)]);
        await tester.tapAt(const Offset(121, 130));
        expect(pressed, ['large']);
      }
    });

    testWidgets('misses what has nothing to press just now', (tester) async {
      await show(tester, const [(name: 'small', place: Rect.fromLTWH(100, 100, 20, 60), isWide: false)]);
      await tester.tapAt(const Offset(123, 130));
      expect(pressed, isEmpty);
    });

    testWidgets('misses what lies behind something else', (tester) async {
      await show(tester, const [_small], above: const Positioned.fill(child: ColoredBox(color: Color(0xFF000000))));
      await tester.tapAt(const Offset(123, 130));
      expect(pressed, isEmpty);
    });

    testWidgets('has the same room on the glass when everything is drawn larger', (tester) async {
      await show(tester, const [_small], scale: 2);
      await tester.tapAt(const Offset(2 * 121, 2 * 130));
      await tester.tapAt(const Offset(2 * 125, 2 * 130));
      expect(pressed, ['small']);
    });
  });

  testWidgets('a mouse presses only what it is on', (tester) async {
    await show(tester, const [_small]);
    hands.useMouse();
    await tester.tapAt(const Offset(123, 130));
    expect(pressed, isEmpty);
  });

  testWidgets('what is gone is forgotten', (tester) async {
    await show(tester, const [_small]);
    expect(hands.reachable, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    expect(hands.reachable, isEmpty);
  });

  group('everything has room for a finger', () {
    for (final device in const [Size(390, 844), Size(844, 390), Size(1180, 820)]) {
      Future<TestContext> open(WidgetTester tester) async {
        final ctx = TestContext(tester, newLibraries(4));
        await ctx.start(phone: device);
        return ctx;
      }

      testWidgets('at home on $device', (tester) async {
        final ctx = await open(tester);
        expectTargets(tester);
        await ctx.finish();
      });

      testWidgets('on a page and over a video on $device', (tester) async {
        final ctx = await open(tester);
        await ctx.press([down, select]);
        expect(find.byType(DetailsScreen), findsOneWidget);
        ctx.services.hands!.useFinger();
        expectTargets(tester);

        await ctx.press([select]);
        await ctx.press([down]);
        ctx.services.hands!.useFinger();
        expect(find.byType(HandControls), findsOneWidget);
        expectTargets(tester);
        await ctx.finish();
      });
    }
  });
}
