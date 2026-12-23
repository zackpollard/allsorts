import 'package:client/components/observe.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('follows the values it was given last, such as those of the next person', (tester) async {
    final before = Observable('small');
    final after = Observable('small');
    var builds = 0;
    Future<void> show(Observable<String> size) => tester.pumpWidget(
      ObserveAll(
        [size],
        builder: (_) {
          builds++;
          return Text(size.value, textDirection: TextDirection.ltr);
        },
      ),
    );
    await show(before);
    await show(after);

    after.value = 'large';
    await tester.pump();

    expect(find.text('large'), findsOneWidget);
    final last = builds;
    before.value = 'largest';
    await tester.pump();
    expect(builds, last);
  });
}
