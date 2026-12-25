import 'package:client/components/kept_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final log = <String>[];
  void load() => log.add('load');
  void tick() => log.add('tick');

  setUp(log.clear);

  BuildContext at(WidgetTester tester, String name) => tester.element(find.text(name, skipOffstage: false));

  Future<void> show(WidgetTester tester, {required bool isShown, List<String> names = const ['a', 'b']}) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: KeptPage(
            isShown: isShown,
            child: Column(children: [for (final name in names) Text(name, key: ValueKey(name))]),
          ),
        ),
      );

  testWidgets('does everything at once on a page that is not kept, or is the one that is shown', (tester) async {
    await tester.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Text('a')));
    KeptPage.whenShown(at(tester, 'a'), load);
    expect(log, ['load']);

    await show(tester, isShown: true);
    KeptPage.whenShown(at(tester, 'a'), load);

    expect(log, ['load', 'load']);
  });

  testWidgets('does each thing once when it is shown again, however often it was wanted', (tester) async {
    await show(tester, isShown: false);
    for (final act in [load, tick, load, load]) {
      KeptPage.whenShown(at(tester, 'a'), act);
    }
    await show(tester, isShown: false);
    expect(log, isEmpty);

    await show(tester, isShown: true);
    expect(log, unorderedEquals(['load', 'tick']));
    await show(tester, isShown: false);
    await show(tester, isShown: true);

    expect(log, hasLength(2));
  });

  testWidgets('counts what is wanted in the frame that shows it again as the same', (tester) async {
    await show(tester, isShown: false);
    KeptPage.whenShown(at(tester, 'a'), load);

    tester.binding.addPostFrameCallback((_) => KeptPage.whenShown(at(tester, 'a'), load));
    await show(tester, isShown: true);
    expect(log, ['load']);

    KeptPage.whenShown(at(tester, 'a'), load);
    expect(log, ['load', 'load']);
  });

  testWidgets('does nothing for what is gone by then', (tester) async {
    await show(tester, isShown: false);
    KeptPage.whenShown(at(tester, 'a'), load);
    KeptPage.whenShown(at(tester, 'b'), tick);

    await show(tester, isShown: false, names: const ['b']);
    await show(tester, isShown: true, names: const ['b']);

    expect(log, ['tick']);
  });
}
