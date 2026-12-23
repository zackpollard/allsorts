import 'package:client/components/kept.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('leaves the child alone until it looks different', (tester) async {
    var built = 0;
    Future<void> show(String name, {required bool isOn}) => tester.pumpWidget(
      Kept(
        looks: (name, isOn),
        builder: () {
          built++;
          return Text('$name $isOn', textDirection: TextDirection.ltr);
        },
      ),
    );

    await show('One', isOn: false);
    await show('One', isOn: false);
    expect(built, 1);

    await show('One', isOn: true);
    expect(built, 2);
    expect(find.text('One true'), findsOneWidget);
  });
}
