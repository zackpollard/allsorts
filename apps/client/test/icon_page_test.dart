import 'package:client/app_icon.dart';
import 'package:client/components/app_sign.dart';
import 'package:client/components/focus_frame.dart';
import 'package:client/components/lower_edge.dart';
import 'package:client/icons.dart';
import 'package:client/platform/platform.dart';
import 'package:client/screens/settings/icon_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';

const _names = ['Sunset', 'Sea green', 'Moonlight', 'Coral reef', 'Jellyfin blue', 'Bright'];

final _signs = find.descendant(of: find.byType(IconPage), matching: find.byType(AppSign));

AppSign _findHighlighted() =>
    _signs.evaluate().singleWhere((sign) => sign.findAncestorWidgetOfExactType<FocusFrame>()!.isFocused).widget
        as AppSign;

/// The one with a tick, by its name.
String _present(WidgetTester tester) {
  final face = find.ancestor(of: find.byIcon(AppIcons.check), matching: find.byType(Column)).first;
  return tester.widget<Text>(find.descendant(of: face, matching: find.byType(Text))).data!;
}

Future<TestContext> _open(
  WidgetTester tester, {
  AppIcon? icon = AppIcon.sunset,
  IconReach reach = IconReach.everywhere,
  Size? window,
  Size? phone,
  EdgeInsets edges = EdgeInsets.zero,
  double textScale = 1,
}) async {
  final ctx = TestContext(tester, {});
  ctx.platform.iconChoice = FakeIconChoice(reach: reach)..icon.value = icon;
  await ctx.start(window: window, phone: phone, edges: edges, textScale: textScale);
  await ctx.openSettings('Display');
  await ctx.choose('App icon');
  return ctx;
}

void main() {
  testWidgets('one press changes the icon, and the page stays', (tester) async {
    final ctx = await _open(tester, icon: AppIcon.moonlight);
    expect([for (final name in _names) find.text(name).evaluate().length], everyElement(1));
    expect((_present(tester), _findHighlighted().icon), ('Moonlight', AppIcon.moonlight));

    await ctx.press([down, left, select]);

    expect(ctx.platform.iconChoice!.icon.value, AppIcon.jellyfinBlue);
    expect((_present(tester), _findHighlighted().icon), ('Jellyfin blue', AppIcon.jellyfinBlue));
    await ctx.back();
    expect(find.text('Jellyfin blue'), findsOneWidget, reason: 'the row says which one it is');
    expect(ctx.isHighlighted('App icon'), isTrue);
    await ctx.finish();
  });

  testWidgets('an icon that the device refuses is not marked', (tester) async {
    final ctx = await _open(tester);
    ctx.platform.iconChoice!.isBroken = true;

    await ctx.press([right, select]);

    expect(_present(tester), 'Sunset');
    expect(find.text('The icon could not be changed'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('nothing is marked before the device has said which one it is', (tester) async {
    final ctx = await _open(tester, icon: null);
    expect(find.byIcon(AppIcons.check), findsNothing);

    ctx.platform.iconChoice!.icon.value = AppIcon.bright;
    await ctx.settle();

    expect(_present(tester), 'Bright');
    await ctx.finish();
  });

  testWidgets('a device whose icon stays as it is has no row for it', (tester) async {
    final ctx = TestContext(tester, {});
    await ctx.start();

    await ctx.openSettings('Display');

    expect(find.text('Typeface'), findsOneWidget);
    expect(find.text('App icon'), findsNothing);
    await ctx.finish();
  });

  for (final (reach, said) in [
    (IconReach.everywhere, 'The home screen shows'),
    (IconReach.whileOpen, 'while it is open.'),
    (IconReach.onWindow, 'you may still see the first one'),
  ]) {
    testWidgets('says how far it goes where that is ${reach.name}', (tester) async {
      final ctx = await _open(tester, reach: reach);

      expect(find.textContaining(said), findsOneWidget);
      await ctx.finish();
    });
  }

  testWidgets('a finger chooses one', (tester) async {
    final ctx = await _open(tester, phone: const Size(390, 844));

    await Fingers(tester).tap(tester.getCenter(_signs.at(3)));
    await ctx.settle();

    expect(_present(tester), 'Coral reef');
    await ctx.finish();
  });

  testWidgets('a screen reader hears the names, and which one it is', (tester) async {
    final semantics = tester.ensureSemantics();
    final ctx = await _open(tester, icon: AppIcon.seaGreen);

    for (final name in _names) {
      expect(
        tester.getSemantics(find.text(name)),
        isSemantics(label: name, isButton: true, isSelected: name == 'Sea green', isInMutuallyExclusiveGroup: true),
      );
    }
    semantics.dispose();
    await ctx.finish();
  });

  for (final (place, window, phone, textScale) in [
    ('a TV', null, null, 1.0),
    ('a window', const Size(1100, 700), null, 1.0),
    ('a phone', null, const Size(390, 844), 1.0),
    ('a phone on its side', null, const Size(844, 390), 1.0),
    ('a phone with large texts', null, const Size(390, 844), 1.6),
  ]) {
    testWidgets('all of them are in sight on $place', (tester) async {
      const edges = EdgeInsets.only(top: 24, bottom: 48);
      final ctx = await _open(tester, window: window, phone: phone, edges: edges, textScale: textScale);
      final page = (phone == null ? EdgeInsets.zero : edges).deflateRect(tester.getRect(find.byType(IconPage)));

      for (final name in _names) {
        final text = tester.getRect(find.text(name));
        expect(page.intersect(text), text, reason: name);
        final words = tester.renderObject<RenderParagraph>(find.text(name));
        expect(words.size.width, greaterThanOrEqualTo(words.getMinIntrinsicWidth(double.infinity)), reason: name);
        expect(words.didExceedMaxLines, isFalse, reason: name);
      }
      expect(tester.getSize(_signs.first).width, greaterThanOrEqualTo(56));
      await ctx.shoot('icons on $place');
      await ctx.finish();
    });
  }

  for (final (place, window, phone, textScale) in [
    ('a low window', const Size(569, 320), null, 1.0),
    ('the smallest window', const Size(320, 320), null, 1.0),
    ('a small phone with texts twice as large', null, const Size(320, 640), 2.0),
  ]) {
    const edges = EdgeInsets.only(top: 24, bottom: 48);
    Future<TestContext> open(WidgetTester tester, AppIcon icon) =>
        _open(tester, icon: icon, window: window, phone: phone, edges: edges, textScale: textScale);

    void expectInSight(WidgetTester tester, List<Finder> parts) {
      final foot = phone == null ? 0.0 : edges.bottom + LowerEdge.fade;
      final page = EdgeInsets.only(bottom: foot).deflateRect(tester.getRect(find.byType(IconPage)));
      for (final part in parts) {
        final rect = tester.getRect(part);
        expect(page.expandToInclude(rect), page, reason: '$rect');
      }
    }

    testWidgets('the page opens with the present one in sight in $place', (tester) async {
      final ctx = await open(tester, AppIcon.bright);

      expectInSight(tester, [find.byWidget(_findHighlighted()), find.byIcon(AppIcons.check), find.text('Bright')]);
      await ctx.shoot('bright in $place');
      await ctx.finish();
    });

    testWidgets('the keys bring the last one into sight in $place', (tester) async {
      final ctx = await open(tester, AppIcon.sunset);

      await ctx.press([down, down, down, right, right]);

      expect(_findHighlighted().icon, AppIcon.bright);
      expectInSight(tester, [find.byWidget(_findHighlighted()), find.text('Bright')]);
      await ctx.finish();
    });
  }

  testWidgets('the page opens at its start where the first one is the present one', (tester) async {
    final ctx = await _open(tester, window: const Size(320, 320));
    final title = tester.getRect(find.text('App icon').last);

    expect(tester.getRect(find.byType(IconPage)).expandToInclude(title).top, 0);
    expect(title.top, greaterThan(0));
    await ctx.finish();
  });
}
