import 'package:client/components/highlight_scroll.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const row = 50.0;

  for (final isShort in [false, true]) {
    final kind = isShort ? 'a list no longer than its rows' : 'a list';

    testWidgets('$kind is at its highlight from the start, and again in another size', (tester) async {
      final built = <int>{};
      var index = 70;
      final scroll = HighlightScroll((viewport) => (index + 0.5) * row - viewport / 2);
      addTearDown(scroll.dispose);
      Future<void> show(double height) => tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              height: height,
              child: ListView.builder(
                controller: scroll,
                shrinkWrap: isShort,
                itemExtent: row,
                itemCount: 100,
                itemBuilder: (_, index) {
                  built.add(index);
                  return Text('$index');
                },
              ),
            ),
          ),
        ),
      );

      await show(500);
      expect(scroll.offset, 70.5 * row - 250);
      expect(built.contains(0), isShort);

      await show(300);
      expect(scroll.offset, 70.5 * row - 150);

      // Nothing else moves it.
      scroll.jumpTo(0);
      await show(300);
      expect(scroll.offset, 0);

      index = 99;
      await show(400);
      expect(scroll.offset, 100 * row - 400);

      index = 0;
      await show(200);
      expect(scroll.offset, 0);
    });
  }

  testWidgets('a list is at its highlight again when each line takes more', (tester) async {
    var extent = row;
    final scroll = HighlightScroll((viewport) => 70.5 * extent - viewport / 2, extentOf: () => extent);
    addTearDown(scroll.dispose);
    Future<void> show() => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListView.builder(
          controller: scroll,
          itemExtent: extent,
          itemCount: 100,
          itemBuilder: (_, index) => Text('$index'),
        ),
      ),
    );
    final viewport = tester.view.physicalSize.height / tester.view.devicePixelRatio;

    await show();
    extent = 80;
    await show();
    expect(scroll.offset, 70.5 * 80 - viewport / 2);

    // Nothing else moves it.
    scroll.jumpTo(0);
    await show();
    expect(scroll.offset, 0);
  });

  testWidgets('goes to the highlight when told, and nowhere without a list', (tester) async {
    var index = 0;
    final scroll = HighlightScroll((_) => index * row);
    addTearDown(scroll.dispose);
    scroll.reveal();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListView.builder(
          controller: scroll,
          itemExtent: row,
          itemCount: 100,
          itemBuilder: (_, index) => Text('$index'),
        ),
      ),
    );
    index = 10;
    scroll.reveal();
    await tester.pump();
    expect(scroll.offset, 0);
    await tester.pumpAndSettle();
    expect(scroll.offset, 10 * row);

    index = 100;
    scroll.reveal(duration: Duration.zero);
    expect(scroll.offset, scroll.position.maxScrollExtent);
  });
}
