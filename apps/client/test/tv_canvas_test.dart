import 'package:client/components/tv_canvas.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (screen, zoom, isNear, canvas, growth) in const [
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
    (Size(3440, 1440), 300, true, Size(3440 / 3, 480), 1.0),
    // Small windows and phones.
    (Size(800, 600), 100, true, Size(800, 600), 1.0),
    (Size(390, 844), 100, true, Size(390, 844), 1.0),
    (Size(844, 390), 110, true, Size(844 / 1.1, 390 / 1.1), 1.0),
    // More than fits.
    (Size(390, 844), 150, true, Size(320, 844 * 320 / 390), 1.0),
    (Size(844, 390), 150, true, Size(844 * 320 / 390, 320), 1.0),
    (Size(200, 200), 100, true, Size(320, 320), 1.0),
  ]) {
    final place = isNear ? 'nearby' : 'across the room';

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
          isNear: isNear,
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
    const child = TvCanvas(isNear: true, child: Placeholder());
    await tester.pumpWidget(child);
    final state = tester.element(find.byType(Placeholder));

    tester.view.physicalSize = Size.zero;
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(tester.element(find.byType(Placeholder)), same(state));
  });

  test('a TV and a window have room for different levels', () {
    final tv = TvCanvas.roomOn(const Size(1200, 675), isNear: false);
    final window = TvCanvas.roomOn(const Size(1920, 1080), isNear: true);

    expect(tv.choices(100), [80, 90, 100, 110, 125]);
    expect(window.choices(100), [DisplayZoom.automatic, ...DisplayZoom.levels]);
  });

  for (final (window, textScale, level) in const [
    (Size(900, 600), 1.0, 100),
    (Size(1280, 800), 1.0, 100),
    (Size(1366, 768), 1.0, 100),
    (Size(1440, 900), 1.0, 110),
    (Size(1920, 1080), 1.0, 125),
    // Filled, but for a bar of the desktop and one of its own.
    (Size(1920, 1010), 1.0, 125),
    (Size(2560, 1440), 1.0, 150),
    (Size(3440, 1440), 1.0, 150),
    (Size(3840, 2160), 1.0, 200),
    // A tall one is not large.
    (Size(1080, 1920), 1.0, 100),
    (Size(1280, 800), 1.25, 125),
    (Size(2560, 1440), 1.5, 250),
  ]) {
    test('a window of ${window.width} x ${window.height} begins at $level % where texts are $textScale as large', () {
      expect(TvCanvas.roomOn(window, isNear: true, textScale: textScale).fitting, level);
    });
  }

  test('a TV has nothing that depends on its size', () {
    expect(TvCanvas.roomOn(const Size(3840, 2160), isNear: false).fitting, isNull);
  });

  testWidgets('until someone chooses, a page is as large as suits the window and what the computer does', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1280, 800)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.25;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      const TvCanvas(
        zoom: DisplayZoom.automatic,
        isNear: true,
        child: SizedBox.expand(child: Placeholder()),
      ),
    );
    Size canvas() => tester.renderObject<RenderBox>(find.byType(Placeholder)).size;
    expect(canvas(), const Size(1024, 640));

    tester.view.physicalSize = const Size(2560, 1440);
    tester.platformDispatcher.textScaleFactorTestValue = 1;
    await tester.pump();

    expect(canvas().width, closeTo(2560 / 1.5, 0.01));
  });
}
