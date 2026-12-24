import 'dart:async';

import 'package:client/components/option_menu.dart';
import 'package:client/components/pressable.dart';
import 'package:client/components/quiet_panel.dart';
import 'package:client/components/setting_list.dart';
import 'package:client/components/sheet.dart';
import 'package:client/components/spinner.dart';
import 'package:client/constants.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

List<Option<int>> newOptions(int count) => [
  for (var i = 0; i < count; i++) Option(value: i, label: 'Choice $i', detail: 'What it does'),
];

void main() {
  Future<TestContext> begin(WidgetTester tester, {Size phone = _phone, double textScale = 1}) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: phone, edges: _edges, textScale: textScale);
    return ctx;
  }

  BuildContext pageOf(WidgetTester tester) => tester.element(find.byType(HomeShell));

  Future<Option<int>?> choose(TestContext ctx, List<Option<int>> options, {Future<List<Option<int>>>? update}) =>
      showOptions(pageOf(ctx.tester), title: 'Subtitles', options: options, update: update);

  /// The ground of what is over the page.
  Rect sheetIn(WidgetTester tester) => tester.getRect(
    find
        .ancestor(
          of: find.text('Subtitles'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                (widget.color ?? (widget.decoration as BoxDecoration?)?.color) == Palette.surface,
          ),
        )
        .first,
  );

  double topOf(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

  for (final size in const [_phone, Size(844, 390), Size(820, 1180)]) {
    testWidgets('a screen reader can leave a menu on ${size.width.round()} by ${size.height.round()}', (tester) async {
      final semantics = tester.ensureSemantics();
      final ctx = await begin(tester, phone: size);
      final close = find.semantics.byLabel('Close');
      expect(close, findsNothing);

      for (final leave in [
        () => tester.semantics.tap(close),
        () => tester.semantics.performAction(close, SemanticsAction.dismiss),
      ]) {
        final choice = choose(ctx, newOptions(3));
        await ctx.settle();
        final read = [
          for (final node in tester.semantics.simulatedAccessibilityTraversal())
            if (node.label.isNotEmpty) node.label.split('\n').first,
        ];
        expect(read, ['Subtitles', 'Choice 0', 'Choice 1', 'Choice 2', 'Close']);

        leave();
        await ctx.settleMessages();
        await ctx.settle();
        expect(find.text('Subtitles'), findsNothing);
        expect(await choice, isNull);
      }
      semantics.dispose();
      await ctx.finish();
    });
  }

  for (final size in const [Size(844, 390), Size(820, 1180)]) {
    testWidgets('long names can be read to their end on ${size.width.round()} by ${size.height.round()}', (
      tester,
    ) async {
      final ctx = await begin(tester, phone: size);
      const names = [
        'English - Dolby Digital Plus - 5.1 - for people who see little, with a second voice that says what happens',
        'English - Dolby Digital Plus - 5.1 - for people who see little, with a second voice that says who speaks',
      ];
      choose(ctx, [for (final (i, name) in names.indexed) Option(value: i, label: name)]).ignore();
      await ctx.settle();

      for (final name in names) {
        expect(tester.renderObject<RenderParagraph>(find.text(name)).didExceedMaxLines, isFalse);
      }
      expect(tester.getRect(find.text(names[0])).bottom, lessThan(tester.getRect(find.text(names[1])).top));
      await ctx.finish();
    });
  }

  group('on a narrow page', () {
    testWidgets('a menu comes from below and is as high as what is in it', (tester) async {
      final ctx = await begin(tester);

      final choice = choose(ctx, newOptions(3));
      await ctx.settle();

      final sheet = sheetIn(tester);
      expect((sheet.left, sheet.right, sheet.bottom), (0, 390, 844));
      expect(sheet.height, inInclusiveRange(3 * 56, 400));
      expect(tester.getRect(find.byType(OptionRow).last).bottom, lessThanOrEqualTo(844 - 34));
      expectTargets(tester);

      await ctx.fingers.tap(tester.getCenter(find.text('Choice 1')));
      await ctx.settle();
      expect((await choice)?.value, 1);
      await ctx.finish();
    });

    testWidgets('a long menu leaves a tenth of the page and scrolls to its end', (tester) async {
      final ctx = await begin(tester);

      choose(ctx, newOptions(40)).ignore();
      await ctx.settle();
      expect(sheetIn(tester).height, closeTo(844 * 0.9, 0.01));

      for (var i = 0; i < 8; i++) {
        await ctx.fingers.throwAcross(const Offset(200, 700), const Offset(200, 200));
        await tester.pumpAndSettle();
      }
      expect(tester.getRect(find.byType(OptionRow).last).bottom, closeTo(844 - 34 - 8, 0.01));
      expect(find.text('Choice 39'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('a menu grows with what comes later, and stays at the foot', (tester) async {
      final ctx = await begin(tester);
      final update = Completer<List<Option<int>>>();
      choose(ctx, newOptions(2), update: update.future).ignore();
      await ctx.settle();
      final before = sheetIn(tester);

      update.complete(newOptions(5));
      await tester.pump();
      await tester.pump();
      await tester.pump(routeDuration * 0.5);
      final halfway = tester.getRect(find.byType(AnimatedSize));
      await ctx.settle();

      final after = tester.getRect(find.byType(AnimatedSize));
      expect(after.height, greaterThan(before.height + 3 * 56));
      expect(halfway.height, inExclusiveRange(before.height, after.height));
      expect(halfway.bottom, 844);
      expect(after.bottom, 844);
      await ctx.finish();
    });

    testWidgets('a tap beside it and Back close it, and a tap on its ground does not', (tester) async {
      final ctx = await begin(tester);
      Future<void> tapBeside() async {
        await ctx.fingers.tap(const Offset(200, 120));
        await ctx.settleMessages();
      }

      for (final leave in [tapBeside, ctx.back]) {
        final choice = choose(ctx, newOptions(3));
        await ctx.settle();
        await tester.pump(doublePressDelay);

        await ctx.fingers.tap(sheetIn(tester).topCenter + const Offset(0, 12));
        await ctx.settle();
        expect(find.text('Subtitles'), findsOneWidget);

        await leave();
        await ctx.settle();
        expect(await choice, isNull);
        expect(find.text('Subtitles'), findsNothing);
      }
      await ctx.finish();
    });

    testWidgets('it follows a finger down, and comes back or goes by how far that was', (tester) async {
      final ctx = await begin(tester);
      final choice = choose(ctx, newOptions(6));
      await ctx.settle();
      final rest = sheetIn(tester);
      final grip = rest.topCenter + const Offset(0, 12);

      await ctx.fingers.pull(grip, grip + const Offset(0, 80));
      expect(sheetIn(tester).top, closeTo(rest.top + 80, 20));
      await ctx.settle();
      expect(sheetIn(tester), rest);

      await ctx.fingers.pull(grip, grip + Offset(0, rest.height * 0.6));
      await ctx.settle();
      expect(find.text('Subtitles'), findsNothing);
      expect(await choice, isNull);
      await ctx.finish();
    });

    testWidgets('it is thrown away from anywhere, also from a row', (tester) async {
      final ctx = await begin(tester);
      choose(ctx, newOptions(6)).ignore();
      await ctx.settle();

      final row = tester.getCenter(find.text('Choice 2'));
      await ctx.fingers.throwAcross(row, row + const Offset(0, 90));
      await ctx.settle();

      expect(find.text('Subtitles'), findsNothing);
      await ctx.finish();
    });

    testWidgets('a finger goes from the list to the sheet and back without a jump', (tester) async {
      final ctx = await begin(tester);
      choose(ctx, newOptions(40)).ignore();
      await ctx.settle();
      final rest = sheetIn(tester);
      final first = topOf(tester, 'Choice 4');
      await ctx.fingers.pull(const Offset(200, 600), const Offset(200, 480));
      await tester.pumpAndSettle();
      final scrolled = first - topOf(tester, 'Choice 4');
      expect(scrolled, inInclusiveRange(90, 120));

      final finger = await tester.startGesture(const Offset(200, 300));
      Future<double> moveTo(double y) async {
        final before = topOf(tester, 'Choice 4');
        await finger.moveTo(Offset(200, y));
        await tester.pump();
        return topOf(tester, 'Choice 4') - before;
      }

      await moveTo(320);
      // From here on the row is always under the finger, whichever of the two moves.
      for (var y = 340.0; y <= 600; y += 20) {
        expect(await moveTo(y), closeTo(20, 0.01), reason: 'down at $y');
      }
      expect(sheetIn(tester).top, greaterThan(rest.top + 100));

      for (var y = 580.0; y >= 240; y -= 20) {
        expect(await moveTo(y), closeTo(-20, 0.01), reason: 'up at $y');
      }
      expect(sheetIn(tester).top, rest.top);
      expect(topOf(tester, 'Choice 4'), lessThan(first));

      await finger.up();
      await ctx.settle();
      expect(sheetIn(tester), rest);
      await ctx.finish();
    });

    testWidgets('two fingers on a touchpad scroll its list and never pull it away', (tester) async {
      final ctx = await begin(tester);
      choose(ctx, newOptions(40)).ignore();
      await ctx.settle();
      final rest = sheetIn(tester);
      final row = topOf(tester, 'Choice 2');

      final hand = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      for (final (way, moved) in [(const Offset(0, -200), -200), (const Offset(0, 500), 0)]) {
        await hand.panZoomStart(const Offset(200, 500));
        for (var i = 1; i <= 10; i++) {
          await hand.panZoomUpdate(const Offset(200, 500), pan: way * (i / 10));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.pump(const Duration(milliseconds: 200));
        await hand.panZoomEnd();
        await tester.pumpAndSettle();

        expect(sheetIn(tester), rest);
        expect(topOf(tester, 'Choice 2') - row, closeTo(moved, 30));
      }
      await ctx.finish();
    });

    testWidgets('it stands above the keyboard, with its button in sight', (tester) async {
      final ctx = await begin(tester);
      showPanel<void>(
        pageOf(tester),
        title: 'Subtitles',
        foot: (_) => Pressable(
          onPress: () {},
          child: const SizedBox(height: 52, child: Text('Done')),
        ),
        builder: (_) => OptionList(options: newOptions(20), onSelect: (_) {}),
      ).ignore();
      await ctx.settle();
      final done = tester.getRect(find.byType(Pressable).last);
      expect((done.left, done.right, done.bottom), (16, 374, 844 - 34 - 12));

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await ctx.settle();

      expect(sheetIn(tester).bottom, 844 - 300);
      expect(sheetIn(tester).top, greaterThanOrEqualTo(47));
      expect(tester.getRect(find.byType(Pressable).last).bottom, 844 - 300 - 12);
      expectTargets(tester);

      // Half of a screen, with nothing left above the keyboard.
      tester.view.physicalSize = const Size(390, 330);
      await ctx.settle();
      expect(sheetIn(tester).height, 0);
      tester.view.viewInsets = FakeViewPadding.zero;
      await ctx.settle();
      expect(sheetIn(tester).height, greaterThan(200));
      await ctx.finish();
    });

    testWidgets('one that opens from another takes its place, with a way back', (tester) async {
      final ctx = await begin(tester);
      double shownOf(String text) => tester
          .widgetList<FadeTransition>(find.ancestor(of: find.text(text), matching: find.byType(FadeTransition)))
          .fold(1, (shown, fade) => shown * fade.opacity.value);
      showPanel<void>(
        pageOf(tester),
        title: 'Subtitles',
        builder: (_) => SettingList(
          rows: [
            SettingRow(
              label: 'Size',
              onSelect: (context) => showOptions(context, title: 'How large', options: newOptions(3)),
            ),
          ],
        ),
      ).ignore();
      await ctx.settle();
      expect(find.bySemanticsLabel('Back'), findsNothing);
      final dark = await ctx.brightestIn(const Rect.fromLTRB(0, 60, 390, 200));

      await ctx.fingers.tap(tester.getCenter(find.text('Size')));
      await ctx.settle();
      expect((shownOf('Subtitles'), shownOf('How large')), (0, 1));
      expect(await ctx.brightestIn(const Rect.fromLTRB(0, 60, 390, 200)), dark, reason: 'no darker than before');
      expectTargets(tester);

      await ctx.fingers.tap(tester.getCenter(find.bySemanticsLabel('Back')));
      await ctx.settle();
      expect(find.text('How large'), findsNothing);
      expect(shownOf('Subtitles'), 1);

      await ctx.back();
      await ctx.settle();
      expect(find.text('Subtitles'), findsNothing);
      await ctx.finish();
    });

    testWidgets('what has to stay in sight above it does, also when another one opens from it', (tester) async {
      final ctx = await begin(tester);
      final height = ValueNotifier(300.0);
      addTearDown(height.dispose);
      late BuildContext page;
      Navigator.of(pageOf(tester))
          .push(
            PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => InSight(
                height: height,
                child: Builder(
                  builder: (context) {
                    page = context;
                    return const ColoredBox(color: Palette.text, child: SizedBox.expand());
                  },
                ),
              ),
            ),
          )
          .ignore();
      await ctx.settle();
      Future<Color> above() => ctx.brightestIn(const Rect.fromLTRB(0, 60, 390, 290));
      final untouched = await above();

      showPanel<void>(
        page,
        title: 'Size',
        builder: (_) => SettingList(
          rows: [
            SettingRow(
              label: 'Which',
              onSelect: (context) => showOptions(context, title: 'Subtitles', options: newOptions(40)),
            ),
          ],
        ),
      ).ignore();
      await ctx.settle();
      await ctx.fingers.tap(tester.getCenter(find.text('Which')));
      await ctx.settle();
      expect(sheetIn(tester).top, 300);
      expect(await above(), untouched);

      height.value = 420;
      await ctx.settle();
      expect(sheetIn(tester).top, 420, reason: 'such as after the phone was turned');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await ctx.settle();
      expect(sheetIn(tester).top, lessThan(300), reason: 'someone who types needs the room');
      await ctx.finish();
    });

    testWidgets('it takes no more than it needs while something is on its way', (tester) async {
      final ctx = await begin(tester);
      showPanel<void>(
        pageOf(tester),
        title: 'Subtitles',
        builder: (_) => LoadingPanel(focusNode: FocusNode()),
      ).ignore();
      await tester.pump();
      await tester.pump(routeDuration);

      expect(find.byType(Spinner), findsOneWidget);
      expect(sheetIn(tester).height, lessThan(300));
      await ctx.finish();
    });

    testWidgets('it fades for someone who wants less movement', (tester) async {
      final ctx = await begin(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await ctx.settle();

      choose(ctx, newOptions(3)).ignore();
      await tester.pump();
      await tester.pump(routeDuration * 0.5);
      final halfway = sheetIn(tester);
      await ctx.settle();

      expect(sheetIn(tester), halfway);
      await ctx.finish();
    });

    testWidgets('names and what is said about them go on in more lines', (tester) async {
      const long = 'Everything that this film has to offer, in the order in which it was found on the server';
      for (final textScale in [1.0, 2.0]) {
        final ctx = await begin(tester, textScale: textScale);
        final chosen = choose(ctx, const [
          Option(value: 0, label: 'Short'),
          Option(value: 1, label: long, detail: '$long. $long.'),
          Option(value: 2, label: 'Last'),
        ]);
        await ctx.settle();

        final [short, row, last] = tester.widgetList(find.byType(OptionRow)).map((row) {
          return tester.getRect(find.byWidget(row));
        }).toList();
        expect(row.height, greaterThan(short.height * 1.5));
        expect((row.top, last.top), (short.bottom, row.bottom));
        for (final text in tester.renderObjectList<RenderBox>(
          find.descendant(
            of: find.byWidget(tester.widget(find.byType(OptionRow).at(1))),
            matching: find.byType(RichText),
          ),
        )) {
          final place = text.localToGlobal(Offset.zero) & text.size;
          expect(place.top >= row.top && place.bottom <= row.bottom, isTrue, reason: 'nothing is cut at $textScale');
        }
        expectTargets(tester);

        await ctx.fingers.tap(last.center);
        await ctx.settle();
        expect((await chosen)?.value, 2);
        await ctx.finish();
      }
    });
  });

  testWidgets('with more room it is at the side, and stays open with what is in it when the phone is turned', (
    tester,
  ) async {
    final ctx = await begin(tester);
    choose(ctx, newOptions(40)).ignore();
    await ctx.settle();
    await ctx.fingers.pull(const Offset(200, 600), const Offset(200, 300));
    await tester.pumpAndSettle();
    final list = tester.state(find.byType(OptionList<int>));

    for (final (size, width) in [(const Size(844, 390), 400), (const Size(1180, 820), 460)]) {
      tester.view.physicalSize = size;
      await ctx.settle();

      final panel = sheetIn(tester);
      expect((size.width - panel.left, panel.top, panel.bottom), (width, 0, size.height));
      expect(tester.state(find.byType(OptionList<int>)), list);
    }
    await ctx.finish();
  });
}
