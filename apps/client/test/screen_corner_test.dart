import 'package:client/app.dart';
import 'package:client/constants.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  group('the corner is back when what took it along', () {
    final scroll = ScrollController();
    final page = ValueNotifier<Widget>(const SizedBox());
    Widget newList(String name) => ListView(
      key: ValueKey(name),
      controller: scroll,
      children: [for (var i = 0; i < 40; i++) SizedBox(height: 100, child: Text('$name $i'))],
    );

    final changes = <String, void Function()>{
      'scrolls back': () => scroll.jumpTo(0),
      'is put back without scrolling': () => scroll.position.correctPixels(0),
      'makes way for another list': () => page.value = newList('second'),
      'makes way for something that never scrolls': () => page.value = const Text('Nothing here'),
    };
    for (final MapEntry(key: name, value: change) in changes.entries) {
      testWidgets(name, (tester) async {
        final ctx = TestContext(tester, const {});
        await ctx.start();
        page.value = newList('first');
        final screen = ValueListenableBuilder(valueListenable: page, builder: (_, page, _) => page);
        Navigator.of(tester.element(find.text('Home').first)).push(screenRoute<void>(screen)).ignore();
        await ctx.settle();
        double seen() => tester.widget<AnimatedOpacity>(find.byKey(const ValueKey('corner')).last).opacity;
        expect(seen(), 1);
        scroll.jumpTo(500);
        await ctx.settle();
        expect(seen(), 0);

        change();
        page.value is ListView ? tester.renderObject(find.byType(Viewport).last).markNeedsLayout() : null;
        await ctx.settle(scrollDuration);

        expect(seen(), 1);
        await ctx.finish();
      });
    }
  });
}
