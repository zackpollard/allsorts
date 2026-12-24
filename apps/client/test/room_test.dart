import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:client/components/edges.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/room.dart';
import 'package:client/components/room_text.dart';
import 'package:client/components/tv_canvas.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// What is on a [screen] gets to know about it.
  Future<T> readOn<T>(
    WidgetTester tester,
    Size screen,
    T Function(BuildContext context) read, {
    int zoom = 100,
    bool isNear = true,
    MediaQueryData media = const MediaQueryData(),
    TextDirection language = TextDirection.ltr,
  }) async {
    tester.view
      ..physicalSize = screen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late T answer;
    await tester.pumpWidget(
      MediaQuery(
        data: media,
        child: Directionality(
          textDirection: language,
          child: TvCanvas(
            zoom: zoom,
            isNear: isNear,
            child: Builder(
              builder: (context) {
                answer = read(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    return answer;
  }

  for (final (screen, zoom, step, isLow, hasColumn) in const [
    (Size(599, 900), 100, RoomStep.narrow, false, false),
    (Size(600, 900), 100, RoomStep.middle, false, false),
    (Size(999, 700), 100, RoomStep.middle, false, false),
    (Size(1000, 700), 100, RoomStep.wide, false, false),
    (Size(1280, 479), 100, RoomStep.wide, true, true),
    (Size(1280, 480), 100, RoomStep.wide, false, false),
    // A phone, and the same one on its side.
    (Size(390, 844), 100, RoomStep.narrow, false, false),
    (Size(844, 390), 100, RoomStep.middle, true, true),
    // Only beside a column that leaves a page as much as one of middle width needs.
    (Size(675, 390), 100, RoomStep.middle, true, false),
    (Size(676, 390), 100, RoomStep.middle, true, true),
    // The level counts as well.
    (Size(659, 900), 110, RoomStep.narrow, false, false),
    (Size(660, 900), 110, RoomStep.middle, false, false),
    (Size(1249, 900), 125, RoomStep.middle, false, false),
    (Size(1250, 900), 125, RoomStep.wide, false, false),
    (Size(800, 560), 80, RoomStep.wide, false, false),
    (Size(1280, 527), 110, RoomStep.wide, true, true),
    (Size(1280, 528), 110, RoomStep.wide, false, false),
  ]) {
    final form = [step.name, if (isLow) 'low', if (hasColumn) 'has a column'].join(', ');
    testWidgets('$screen at $zoom % is $form', (tester) async {
      final room = Room(step: step, isLow: isLow, hasColumn: hasColumn);
      expect(await readOn(tester, screen, Room.of, zoom: zoom), room);
    });
  }

  for (final screen in const [Size(1920, 1080), Size(3840, 2160), Size(2560, 1080)]) {
    testWidgets('a TV of $screen has all sizes as ever at every level', (tester) async {
      final styles = [TextStyles.display, TextStyles.title, TextStyles.heading, TextStyles.body, TextStyles.label];
      for (final zoom in [80, 90, 100, 110, 125, 150]) {
        final room = await readOn(tester, screen, Room.of, zoom: zoom, isNear: false);
        final margins = await readOn(tester, screen, Room.marginsOf, zoom: zoom, isNear: false);
        final texts = await readOn(tester, screen, MediaQuery.textScalerOf, zoom: zoom, isNear: false);

        expect(room, const Room());
        expect(margins, const EdgeInsetsDirectional.symmetric(horizontal: Sizes.gutter));
        expect([for (final TextStyle(:fontSize!) in styles) texts.scale(fontSize)], [46, 30, 21, 18, 17]);
        expect(texts, TextScaler.noScaling);
      }
      expect(
        (Room().titleTop, Room().cardGap, Room().poster, Room().wide, Room().strip, Room().square, Room().portrait),
        (Sizes.titleTop, Sizes.cardGap, Sizes.poster, Sizes.wide, Sizes.strip, Sizes.square, Sizes.portrait),
      );
    });
  }

  for (final (screen, margin, sizes) in const [
    (Size(1280, 800), 56.0, [46, 30, 21, 18, 17, 15]),
    (Size(820, 1180), 32.0, [40, 28, 21, 18, 17, 15]),
    (Size(390, 844), 16.0, [34, 26, 19, 16, 16, 14]),
    (Size(844, 390), 20.0, [30, 24, 18, 16, 16, 14]),
  ]) {
    testWidgets('$screen has the margin and the texts that suit it', (tester) async {
      const onTv = [46.0, 30.0, 21.0, 18.0, 17.0, 15.0];
      final (room, texts) = await readOn(
        tester,
        screen,
        (context) => (Room.of(context), MediaQuery.textScalerOf(context)),
      );

      expect(room.margin, margin);
      expect(onTv.map(texts.scale), sizes);
      // In between and beyond as well, and never a larger one that comes out smaller.
      final all = [for (var size = 10.0; size <= 60; size++) texts.scale(size)];
      expect(all, orderedEquals([...all]..sort()));
      expect(texts.scale(11), 11);
      expect(texts.scale(92), sizes.first * 2);
    });
  }

  group('a grid', () {
    for (final (screen, shape, count, width) in const [
      // As ever, with what is left over at the end of the rows.
      (Size(1280, 800), CardShape.poster, 7, 146.0),
      (Size(1280, 800), CardShape.wide, 4, 262.0),
      // Four large ones. A fifth would make them smaller than in a row.
      (Size(820, 1180), CardShape.poster, 4, 774 / 4 - 18),
      // A little smaller, rather than one less.
      (Size(390, 844), CardShape.poster, 3, 370 / 3 - 12),
      (Size(360, 640), CardShape.poster, 3, 340 / 3 - 12),
      (Size(320, 640), CardShape.poster, 2, 300 / 2 - 12),
      (Size(844, 390), CardShape.poster, 7, 816 / 7 - 12),
      // Never less than one.
      (Size(320, 640), CardShape.wide, 1, 288.0),
    ]) {
      testWidgets('has $count cards of a ${shape.name} side by side on $screen', (tester) async {
        final (:columns, :card) = await readOn(tester, screen, shape.gridOn);

        expect(columns, count);
        expect(card.width, moreOrLessEquals(width));
        final usual = shape.sizeIn(Room.on(screen));
        expect(card.aspectRatio, moreOrLessEquals(usual.aspectRatio));
      });
    }

    testWidgets('leaves its sides to a notch', (tester) async {
      final (:columns, :card) = await readOn(
        tester,
        const Size(844, 390),
        CardShape.poster.gridOn,
        media: const MediaQueryData(viewPadding: EdgeInsets.symmetric(horizontal: 59)),
      );

      expect(columns, 6);
      expect(card.width, moreOrLessEquals(698 / 6 - 12));
    });
  });

  group('a device that wants large texts', () {
    Future<(double units, double words, double growth)> read(
      WidgetTester tester,
      double textScale, {
      int zoom = DisplayZoom.automatic,
      Size screen = const Size(390, 844),
      bool isNear = true,
    }) => readOn(
      tester,
      screen,
      zoom: zoom,
      isNear: isNear,
      media: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      (context) =>
          (MediaQuery.sizeOf(context).width, MediaQuery.textScalerOf(context).scale(18), RoomText.growthOf(context)),
    );

    testWidgets('gets everything larger for as long as there is room for it', (tester) async {
      final (units, words, growth) = await read(tester, 1.1);

      expect(units, moreOrLessEquals(390 / 1.1));
      expect((words, growth), (16, 1));
    });

    testWidgets('gets the rest of it on texts alone', (tester) async {
      final (units, words, growth) = await read(tester, 2);

      expect(units, moreOrLessEquals(320));
      // On the screen they are twice as large as usual.
      expect(words * 390 / 320, moreOrLessEquals(32));
      expect(growth, moreOrLessEquals(2 * 320 / 390));
    });

    testWidgets('gives way to a level that someone chose', (tester) async {
      final (units, words, growth) = await read(tester, 2, zoom: 100);

      expect((units, words, growth), (390, 16, 1));
    });

    testWidgets('is no TV', (tester) async {
      final (units, words, growth) = await read(tester, 2, zoom: 100, screen: const Size(1920, 1080), isNear: false);

      expect((units, words, growth), (1280, 18, 1));
    });
  });

  group('what the system has at the sides', () {
    const sides = MediaQueryData(viewPadding: EdgeInsets.only(left: 66, right: 33));

    for (final (zoom, start, end) in const [(100, 66.0, 33.0), (110, 60.0, 30.0), (60, 110.0, 55.0)]) {
      testWidgets('comes on top of the margin at $zoom %', (tester) async {
        final margins = await readOn(tester, const Size(844, 390), Room.marginsOf, zoom: zoom, media: sides);

        final margin = zoom == 60 ? 56 : 20;
        expect(margins.start, moreOrLessEquals(margin + start));
        expect(margins.end, moreOrLessEquals(margin + end));
      });
    }

    testWidgets('is on the other side where people read from the right', (tester) async {
      final margins = await readOn(
        tester,
        const Size(844, 390),
        Room.marginsOf,
        media: sides,
        language: TextDirection.rtl,
      );

      expect(margins, const EdgeInsetsDirectional.only(start: 20 + 33, end: 20 + 66));
    });

    testWidgets('is never what a row reaches into with its own inset', (tester) async {
      Future<EdgeInsetsDirectional> marginsWith(double inset) =>
          readOn(tester, const Size(844, 390), (context) => Room.marginsOf(context, inset: inset), media: sides);

      expect(await marginsWith(12), const EdgeInsetsDirectional.only(start: 8 + 66, end: 8 + 33));
      expect(await marginsWith(30), const EdgeInsetsDirectional.only(start: 66, end: 33));
    });

    testWidgets('makes the top and the bottom of a page that fills the screen larger where it needs more', (
      tester,
    ) async {
      const media = MediaQueryData(viewPadding: EdgeInsets.only(top: 47, bottom: 34));
      Future<EdgeInsetsDirectional> marginsWith({double? top, double? bottom}) => readOn(
        tester,
        const Size(390, 844),
        (context) => Room.marginsOf(context, top: top, bottom: bottom),
        media: media,
      );

      expect(await marginsWith(top: 40, bottom: 40), const EdgeInsetsDirectional.fromSTEB(16, 47, 16, 40));
      expect(await marginsWith(top: 60, bottom: 0), const EdgeInsetsDirectional.fromSTEB(16, 60, 16, 34));
      expect(await marginsWith(), const EdgeInsetsDirectional.symmetric(horizontal: 16));
    });
  });

  group('a screen that folds', () {
    const bounds = Rect.fromLTWH(0, 330, 660, 22);

    Future<Rect?> hingeWith(
      WidgetTester tester,
      DisplayFeatureType type,
      DisplayFeatureState state, {
      int zoom = 100,
    }) => readOn(
      tester,
      const Size(660, 682),
      Room.hingeOf,
      zoom: zoom,
      media: MediaQueryData(
        displayFeatures: [
          const DisplayFeature(
            bounds: Rect.fromLTWH(300, 0, 20, 20),
            type: DisplayFeatureType.cutout,
            state: DisplayFeatureState.unknown,
          ),
          DisplayFeature(bounds: bounds, type: type, state: state),
        ],
      ),
    );

    testWidgets('tells where, in units of the canvas', (tester) async {
      final hinge = await hingeWith(tester, DisplayFeatureType.fold, DisplayFeatureState.postureHalfOpened, zoom: 110);

      expect(hinge, rectMoreOrLessEquals(const Rect.fromLTWH(0, 300, 600, 20)));
    });

    testWidgets('has nothing to keep clear of while it lies flat', (tester) async {
      expect(await hingeWith(tester, DisplayFeatureType.fold, DisplayFeatureState.postureFlat), isNull);
      expect(await hingeWith(tester, DisplayFeatureType.hinge, DisplayFeatureState.postureFlat), bounds);
    });
  });

  testWidgets('a page is built again when the room is another one, and not with every point of a window', (
    tester,
  ) async {
    var built = 0;
    final page = Builder(
      builder: (context) {
        Room.of(context);
        built++;
        return const SizedBox();
      },
    );
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> pull(Size window) async {
      tester.view.physicalSize = window;
      await tester.pump();
    }

    tester.view.physicalSize = const Size(700, 800);
    await tester.pumpWidget(TvCanvas(isNear: true, child: page));
    await pull(const Size(640, 700));
    await pull(const Size(600, 700));
    expect(built, 1);

    await pull(const Size(590, 700));
    expect(built, 2);
  });

  for (final (screen, sides, left, right) in const [
    (Size(1280, 800), EdgeInsets.zero, 300.0, 980.0),
    (Size(390, 844), EdgeInsets.zero, 16.0, 374.0),
    (Size(844, 390), EdgeInsets.symmetric(horizontal: 100), 120.0, 724.0),
  ]) {
    testWidgets('a column is in the middle of $screen, and clear of its sides', (tester) async {
      tester.view
        ..physicalSize = screen
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(viewPadding: sides),
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: TvCanvas(isNear: true, zoom: 100, child: PageColumn(width: 680, child: Placeholder())),
          ),
        ),
      );

      final column = tester.getRect(find.byType(Placeholder));
      expect((column.left, column.right), (left, right));
    });
  }

  test('without a canvas around it there is all the room of a TV', () {
    expect(const Room().isAmple, isTrue);
    expect(const Room(isLow: true).isAmple, isFalse);
    expect(const Room(step: RoomStep.middle).isAmple, isFalse);
  });

  group('below what is at the top', () {
    /// Of a phone: a notch at the top, a bar at the bottom, and something at a side.
    const media = MediaQueryData(viewPadding: EdgeInsets.fromLTRB(5, 47, 0, 34));

    Future<void> show(WidgetTester tester, Widget child) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: media,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: TvCanvas(isNear: true, child: WithinEdges.below(child: child)),
          ),
        ),
      );
    }

    testWidgets('a page reaches the other edges and knows how much is there', (tester) async {
      late double lower;
      late EdgeInsetsDirectional margins;
      await show(
        tester,
        Builder(
          builder: (context) {
            lower = WithinEdges.lowerOf(context);
            margins = Room.marginsOf(context);
            return const Placeholder();
          },
        ),
      );

      expect(tester.getRect(find.byType(Placeholder)), const Rect.fromLTRB(0, 47, 390, 844));
      expect(lower, 34);
      expect(margins, const EdgeInsetsDirectional.only(start: 16 + 5, end: 16));
    });

    testWidgets('only the picture behind it goes up to the top', (tester) async {
      await show(
        tester,
        const Stack(
          fit: StackFit.expand,
          children: [
            BehindEdges(child: Placeholder(key: Key('picture'))),
            Placeholder(key: Key('words')),
          ],
        ),
      );

      expect(tester.getRect(find.byKey(const Key('picture'))), const Rect.fromLTRB(0, 0, 390, 844));
      expect(tester.getRect(find.byKey(const Key('words'))), const Rect.fromLTRB(0, 47, 390, 844));
    });
  });
}
