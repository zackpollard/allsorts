import 'package:client/components/option_menu.dart';
import 'package:client/components/picture_card.dart';
import 'package:client/components/running_text.dart';
import 'package:client/constants.dart';
import 'package:client/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _long = 'The Extraordinary Voyages of a Lighthouse Keeper';
const _short = 'Low Tide';

/// Two cards beside each other.
Widget _newCards({required String title, bool isFocused = true, MediaQueryData media = const MediaQueryData()}) =>
    MediaQuery(
      data: media,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final hasHighlight in [isFocused, false])
              PictureCard(
                size: Sizes.poster,
                picture: const SizedBox(),
                title: title,
                detail: '2019',
                isFocused: hasHighlight,
              ),
          ],
        ),
      ),
    );

/// How many of the names on screen are running.
int _running(WidgetTester tester) =>
    tester.widgetList(find.descendant(of: find.byType(RunningText), matching: find.byType(CustomPaint))).length;

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    return TestContext.loadRealText();
  });

  testWidgets('a name that is too long runs past once, after a rest, and only the highlighted one', (tester) async {
    await tester.pumpWidget(_newCards(title: _long));
    final height = tester.getSize(find.byType(RunningText).first);

    await tester.pump(runDelay - const Duration(milliseconds: 10));
    expect(_running(tester), 0);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    expect(_running(tester), 1);
    expect(find.text(_long), findsOneWidget);
    expect(tester.getSize(find.byType(RunningText).first), height);

    await tester.pump(const Duration(seconds: 3));
    expect(_running(tester), 1);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
    expect(_running(tester), 0);
    expect(find.text(_long), findsNWidgets(2));
    await tester.pump(const Duration(minutes: 1));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the highlighted choice of a menu runs past as well', (tester) async {
    Widget newRow({required bool isFocused}) => OptionRow(
      option: const Option(value: 0, label: _short, detail: '$_long, $_long'),
      isFocused: isFocused,
      isSelected: false,
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Column(
            children: [
              for (final isFocused in [true, false]) SizedBox(width: 460, child: newRow(isFocused: isFocused)),
            ],
          ),
        ),
      ),
    );

    await tester.pump(runDelay);
    await tester.pump();

    expect(_running(tester), 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a name that fits stays where it is', (tester) async {
    await tester.pumpWidget(_newCards(title: _short));

    await tester.pump(runDelay);
    await tester.pump();

    expect(_running(tester), 0);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('nothing runs once the highlight has moved on', (tester) async {
    await tester.pumpWidget(_newCards(title: _long));
    await tester.pump(runDelay ~/ 2);

    await tester.pumpWidget(_newCards(title: _long, isFocused: false));
    await tester.pump(runDelay);

    expect(find.byType(RunningText), findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('another name on the same card starts over', (tester) async {
    await tester.pumpWidget(_newCards(title: _long));
    await tester.pump(runDelay);
    await tester.pump(const Duration(seconds: 1));

    await tester.pumpWidget(_newCards(title: '$_long, Part Two'));

    expect(_running(tester), 0);
    await tester.pump(runDelay);
    await tester.pump();
    expect(_running(tester), 1);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (name, media) in [
    ('for someone who wants less movement', const MediaQueryData(disableAnimations: true)),
    ('with a screen reader', const MediaQueryData(accessibleNavigation: true)),
  ]) {
    testWidgets('nothing runs $name', (tester) async {
      await tester.pumpWidget(_newCards(title: _long, media: media));

      await tester.pump(runDelay);
      await tester.pump();

      expect(_running(tester), 0);
    });
  }

  testWidgets('nothing runs for someone who wants less of it on an iPhone', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(_newCards(title: _long));

    await tester.pump(runDelay);
    await tester.pump();

    expect(_running(tester), 0);
  });

  testWidgets('nothing runs with a screen reader that only asks for what is on the screen', (tester) async {
    tester.platformDispatcher.semanticsEnabledTestValue = true;
    await tester.pumpWidget(_newCards(title: _long));

    await tester.pump(runDelay);
    await tester.pump();

    expect(_running(tester), 0);
    tester.platformDispatcher.clearSemanticsEnabledTestValue();
  });

  const width = 100.0;
  const arabic = 'رحلات حارس المنارة العجيبة';
  for (final (name, text, app, startsLeft) in [
    ('Latin letters', _long, TextDirection.ltr, true),
    ('Latin letters in an app in Arabic', _long, TextDirection.rtl, true),
    ('Arabic', arabic, TextDirection.rtl, false),
    ('Arabic in an app in English', arabic, TextDirection.ltr, false),
  ]) {
    test('a name in $name starts where it is read from', () {
      final line = TextPainter(
        text: TextSpan(text: text, style: TextStyles.small),
        textDirection: app,
      )..layout();

      final path = pathOf(line, width);

      expect(path, startsLeft ? (from: 0.0, to: width - line.width) : (from: width - line.width, to: 0.0));
      line.dispose();
    });
  }
}
