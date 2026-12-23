import 'package:client/components/tv_canvas.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (screen, displaySize, canvas) in const [
    (Size(1200, 675), DisplaySize.normal, Size(1280, 720)),
    (Size(1200, 675), DisplaySize.larger, Size(1120, 630)),
    (Size(1200, 675), DisplaySize.largest, Size(1000, 562.5)),
    (Size(960, 540), DisplaySize.normal, Size(1280, 720)),
    (Size(1000, 1000), DisplaySize.normal, Size(1280, 1280)),
    (Size(2100, 900), DisplaySize.normal, Size(1680, 720)),
    (Size(2100, 900), DisplaySize.larger, Size(1470, 630)),
  ]) {
    testWidgets('a screen of ${screen.width} x ${screen.height} in the size ${displaySize.name}', (tester) async {
      tester.view
        ..physicalSize = screen
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Size size;

      await tester.pumpWidget(
        TvCanvas(
          displaySize: displaySize,
          child: Builder(
            builder: (context) {
              size = MediaQuery.sizeOf(context);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(size.width, moreOrLessEquals(canvas.width));
      expect(size.height, moreOrLessEquals(canvas.height));
    });
  }
}
