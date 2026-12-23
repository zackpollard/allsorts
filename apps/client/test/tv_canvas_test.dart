import 'package:client/components/tv_canvas.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (screen, zoom, isAtDesk, canvas, growth) in const [
    (Size(1200, 675), 100, false, Size(1280, 720), 1.0),
    (Size(1200, 675), 80, false, Size(1600, 900), 1.25),
    (Size(1200, 675), 125, false, Size(1024, 576), 1.0),
    (Size(960, 540), 100, false, Size(1280, 720), 1.0),
    (Size(1000, 1000), 100, false, Size(1280, 1280), 1.0),
    (Size(2100, 900), 100, false, Size(1680, 720), 1.0),
    (Size(2100, 900), 125, false, Size(1344, 576), 1.0),
    // More than fits.
    (Size(1200, 675), 200, false, Size(1000, 562.5), 1.0),
    (Size(1920, 1080), 100, true, Size(1920, 1080), 1.5),
    (Size(1920, 1080), 60, true, Size(3200, 1800), 2.5),
    (Size(1920, 1080), 150, true, Size(1280, 720), 1.0),
    (Size(800, 600), 100, true, Size(1000, 750), 1.0),
    (Size(3440, 1440), 300, true, Size(1343.75, 562.5), 1.0),
  ]) {
    final place = isAtDesk ? 'at a desk' : 'across the room';

    testWidgets('a screen of ${screen.width} x ${screen.height} $place at $zoom %', (tester) async {
      tester.view
        ..physicalSize = screen
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late MediaQueryData media;
      late double shownGrowth;

      await tester.pumpWidget(
        TvCanvas(
          zoom: zoom,
          isAtDesk: isAtDesk,
          child: Builder(
            builder: (context) {
              media = MediaQuery.of(context);
              shownGrowth = TvCanvas.growth(context);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(media.size.width, moreOrLessEquals(canvas.width));
      expect(media.size.height, moreOrLessEquals(canvas.height));
      expect(media.devicePixelRatio, moreOrLessEquals(screen.width / canvas.width));
      expect(shownGrowth, moreOrLessEquals(growth));
    });
  }

  testWidgets('a window that is put away keeps what is in it', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const child = TvCanvas(isAtDesk: true, child: Placeholder());
    await tester.pumpWidget(child);
    final state = tester.element(find.byType(Placeholder));

    tester.view.physicalSize = Size.zero;
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(tester.element(find.byType(Placeholder)), same(state));
  });

  test('a TV and a window have room for different levels', () {
    final tv = TvCanvas.roomOn(const Size(1200, 675), isAtDesk: false);
    final window = TvCanvas.roomOn(const Size(1920, 1080), isAtDesk: true);

    expect(tv.choices(100), [80, 90, 100, 110, 125]);
    expect(window.choices(100), [60, 70, 80, 90, 100, 110, 125, 150, 175]);
  });
}
