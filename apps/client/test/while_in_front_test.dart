import 'package:client/components/while_in_front.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const every = Duration(minutes: 1);
  late int turns;
  late ValueNotifier<bool> isOpen;

  setUp(() {
    turns = 0;
    isOpen = ValueNotifier(true);
  });

  /// A page that can be kept out of sight, as those of other places are, with a [NavigatorState] for one over it.
  Future<NavigatorState> open(WidgetTester tester, {bool catchesUp = true}) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Navigator(
          key: navigator,
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => ValueListenableBuilder(
              valueListenable: isOpen,
              builder: (_, isOpen, _) => TickerMode(
                enabled: isOpen,
                child: WhileInFront(every: every, onTurn: () => turns++, catchesUp: catchesUp, child: const SizedBox()),
              ),
            ),
          ),
        ),
      ),
    );
    return navigator.currentState!;
  }

  testWidgets('a turn comes again and again', (tester) async {
    await open(tester);

    await tester.pump(every);
    await tester.pump(every);

    expect(turns, 2);
  });

  testWidgets('what came due behind another page is done once when someone is back, and goes on from there', (
    tester,
  ) async {
    final navigator = await open(tester);
    navigator.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const SizedBox())).ignore();
    await tester.pumpAndSettle();
    await tester.pump(every * 5);
    expect(turns, 0);

    navigator.pop();
    await tester.pump();
    expect(turns, 1);
    await tester.pumpAndSettle();
    expect(turns, 1);

    await tester.pump(every);
    expect(turns, 2);
  });

  testWidgets('what need not be made up for waits for the next turn', (tester) async {
    await open(tester, catchesUp: false);
    isOpen.value = false;
    await tester.pump();
    await tester.pump(every * 1.5);

    isOpen.value = true;
    await tester.pump();
    expect(turns, 0);

    await tester.pump(every);
    expect(turns, 1);
  });

  testWidgets('nothing is done early for who comes back before a turn', (tester) async {
    await open(tester);
    isOpen.value = false;
    await tester.pump();
    await tester.pump(every ~/ 2);

    isOpen.value = true;
    await tester.pump();

    expect(turns, 0);
  });
}
