import 'package:client/components/desk_field.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/qr_view.dart';
import 'package:client/screens/player/subtitle_view.dart';
import 'package:client/screens/settings/settings_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _smallPhone = Size(360, 640);
const _lying = Size(844, 390);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

Future<TestContext> _open(
  WidgetTester tester,
  String page, {
  Size phone = _phone,
  EdgeInsets edges = _edges,
  double textScale = 1,
  Size? window,
  String? pin,
}) async {
  final ctx = TestContext(tester, {
    'POST /Users/Configuration': 204,
    'POST /Users/Password': 204,
    'GET /Users/Me': {
      'Id': 'u1',
      'Name': 'Zed',
      'Policy': {'EnableUserPreferenceAccess': true},
      'Configuration': const <String, Object?>{},
    },
    'GET /Localization/Cultures': [
      {'Name': 'Danish', 'DisplayName': 'Danish', 'ThreeLetterISOLanguageName': 'dan'},
    ],
  });
  ctx.platform.otherApps = FakeApps();
  await (window == null ? ctx.start(phone: phone, edges: edges, textScale: textScale) : ctx.start(window: window));
  if (pin != null) {
    await ctx.services.accounts.update(ctx.session.account, (known) => known.copyWith(pin: () => pin));
  }
  await ctx.openSettings(page);
  if (window == null) {
    ctx.services.hands!.useFinger();
    await ctx.settle();
  }
  return ctx;
}

void main() {
  /// Of the page in front. Those below it are still there.
  Rect placeOf(WidgetTester tester, String text) => tester.getRect(
    find.descendant(of: find.byType(SettingsPage), matching: find.text(text)).hitTestable(at: Alignment.centerLeft),
  );

  Finder rowOf(String label) => find.ancestor(of: find.text(label), matching: find.byType(OptionRow));

  Future<void> scrollDown(TestContext ctx, {Size phone = _phone}) async {
    for (var i = 0; i < 4; i++) {
      await ctx.fingers.pull(Offset(200, phone.height - 60), const Offset(200, 160));
    }
    await ctx.settle();
  }

  group('a page of settings on a phone', () {
    testWidgets('begins with its name in one line with its words, and all of it scrolls as one', (tester) async {
      final ctx = await _open(tester, 'Display', phone: _smallPhone);
      final title = placeOf(tester, 'Display');
      final icon = tester.getRect(
        find.descendant(of: find.byType(OptionRow), matching: find.byType(Icon)).hitTestable().first,
      );
      expect((title.left, icon.left), (16, 16));
      expectTargets(tester);

      await ctx.fingers.pull(const Offset(200, 560), const Offset(200, 460));
      await tester.pumpAndSettle();
      expect(find.text('Display').hitTestable(), findsNothing);

      await scrollDown(ctx, phone: _smallPhone);
      final last = placeOf(tester, 'Pictures of episodes in Continue watching and Next up');
      expect(last.bottom, lessThan(640 - 34));
      await ctx.finish();
    });

    testWidgets('is all there for keys, and shows its name again at the first row', (tester) async {
      final ctx = await _open(tester, 'Display', phone: _smallPhone);
      ctx.services.hands!.useKeys();
      final title = placeOf(tester, 'Display');

      await ctx.press([for (var i = 0; i < 20; i++) down]);
      expect(ctx.isHighlighted('Pictures of episodes in Continue watching and Next up'), isTrue);
      expect(find.text('Display').hitTestable(), findsNothing);
      await ctx.press([for (var i = 0; i < 20; i++) up]);

      expect(placeOf(tester, 'Display'), title);
      await ctx.finish();
    });

    testWidgets('keeps its place when the phone is turned', (tester) async {
      final ctx = await _open(tester, 'Playback');
      await ctx.fingers.tap(tester.getCenter(find.text('Play the next episode by itself')));
      await ctx.settle();
      expect(tester.widget<OptionRow>(rowOf('Play the next episode by itself')).option.detail, 'Off');

      tester.view.physicalSize = _lying;
      await ctx.settle();

      expect(find.text('Play the next episode by itself').hitTestable(), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('stays where it is when a setting that was changed adds a line', (tester) async {
      final ctx = await _open(tester, 'Playback');
      await ctx.fingers.pull(const Offset(200, 600), const Offset(200, 540));
      await ctx.settle();
      const label = 'Preferred audio language';
      final place = placeOf(tester, label);
      expect(find.text('Other audio languages'), findsNothing);

      await ctx.fingers.tap(place.center);
      await ctx.settle();
      await ctx.fingers.tap(tester.getCenter(find.text('Danish')));
      await ctx.settle();

      expect(placeOf(tester, 'Other audio languages').top, greaterThan(place.bottom));
      expect(placeOf(tester, label), place);
      await ctx.finish();
    });

    testWidgets('goes no further up than it has to when its last lines go', (tester) async {
      final ctx = await _open(tester, 'Profile', phone: _smallPhone, pin: '1234');
      await scrollDown(ctx, phone: _smallPhone);
      final last = placeOf(tester, 'Sign out');

      await ctx.fingers.tap(tester.getCenter(find.text('Remove PIN')));
      await ctx.settle();
      for (final digit in ['1', '2', '3', '4']) {
        await ctx.fingers.tap(tester.getCenter(find.text(digit)));
      }
      await ctx.settle();

      expect(find.text('Set a PIN').hitTestable(), findsOneWidget);
      expect(placeOf(tester, 'Sign out'), last);
      await ctx.finish();
    });

    testWidgets('has all of its texts whole at the largest size', (tester) async {
      final ctx = await _open(tester, 'About Everyfin', textScale: 2);

      for (final text in tester.widgetList<Text>(
        find.descendant(of: find.byType(SettingsPage), matching: find.byType(Text)),
      )) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.byWidget(text), matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: text.data);
      }
      await ctx.finish();
    });
  });

  for (final (name, phone, edges, textScale) in [
    ('upright', _phone, _edges, 1.0),
    ('small, with the largest texts', _smallPhone, _edges, 2.0),
    ('on its side', _lying, const EdgeInsets.symmetric(horizontal: 59), 1.0),
  ]) {
    testWidgets('libraries that fail to load are said to below the name of the page, and tried again: $name', (
      tester,
    ) async {
      final ctx = await _open(tester, 'Home', phone: phone, edges: edges, textScale: textScale);
      ctx.server.answers['GET /UserViews'] = 500;
      await ctx.choose('Libraries');
      ctx.services.hands!.useFinger();
      await ctx.settle();
      expect(placeOf(tester, 'Libraries').bottom, lessThan(tester.getRect(find.text('Try again')).top));

      ctx.server.answers['GET /UserViews'] = newPage([
        {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
      ]);
      await tester.ensureVisible(find.text('Try again'));
      await ctx.settle();
      await ctx.fingers.tap(tester.getCenter(find.text('Try again').hitTestable()));
      await ctx.settle();

      expect(find.text('Try again'), findsNothing);
      expect(find.text('Films').hitTestable(), findsOneWidget);
      await ctx.finish();
    });
  }

  group('subtitles', () {
    Rect sampleOf(WidgetTester tester) =>
        tester.getRect(find.ancestor(of: find.byType(SubtitleView), matching: find.byType(ClipRRect)).first);

    testWidgets('are shown on a phone that lies on its side, and stay in sight above what changes them', (
      tester,
    ) async {
      final ctx = await _open(tester, 'Subtitles');
      final sample = sampleOf(tester);
      expect((sample.left, sample.right), (16, 374));
      expect(sample.width / sample.height, closeTo(2, 0.2));

      await scrollDown(ctx);
      expect(sampleOf(tester), sample);
      await ctx.fingers.tap(tester.getCenter(find.text('Position')));
      await ctx.settle();

      expect(tester.getRect(find.text('Middle')).top, greaterThan(sample.bottom));
      await ctx.finish();
    });

    testWidgets('are beside the settings where the page is low', (tester) async {
      final ctx = await _open(tester, 'Subtitles', phone: _lying, edges: const EdgeInsets.symmetric(horizontal: 59));

      expect(sampleOf(tester).right, lessThan(placeOf(tester, 'Show subtitles').left));
      await ctx.finish();
    });

    testWidgets('keep their place when a tablet is turned', (tester) async {
      const lying = Size(1180, 820);
      final ctx = await _open(tester, 'Subtitles', phone: lying);
      ctx.services.hands!.useKeys();
      await ctx.press([down, down, down]);
      final label = tester.widget<OptionRow>(find.byWidgetPredicate((row) => row is OptionRow && row.isFocused));
      expect(label.option.label, isNot('Show subtitles'));

      for (final size in [lying.flipped, lying]) {
        tester.view.physicalSize = size;
        await ctx.settle();
        expect(ctx.isHighlighted(label.option.label), isTrue, reason: '$size');
      }
      await ctx.finish();
    });

    testWidgets('go up with the settings where texts are so large that these need the room', (tester) async {
      final ctx = await _open(tester, 'Subtitles', phone: _smallPhone, textScale: 2);
      final sample = sampleOf(tester);

      await ctx.fingers.pull(const Offset(200, 560), const Offset(200, 460));
      await tester.pumpAndSettle();

      expect(sampleOf(tester).top, lessThan(sample.top));
      await ctx.finish();
    });
  });

  for (final (name, phone, edges, textScale) in [
    ('small', _smallPhone, _edges, 1.0),
    ('small, with the largest texts', _smallPhone, _edges, 2.0),
    ('on its side', _lying, const EdgeInsets.symmetric(horizontal: 59), 1.0),
  ]) {
    testWidgets('a new password is typed above the keyboard and below the arrow: $name', (tester) async {
      final ctx = await _open(tester, 'Profile', phone: phone, edges: edges, textScale: textScale);
      await ctx.fingers.tap(tester.getCenter(find.text('Change password')));
      await ctx.settle();
      tester.view.viewInsets = FakeViewPadding(bottom: phone.height * 0.45);
      await ctx.settle();

      for (final (line, text) in ['old', 'new', 'new'].indexed) {
        final field = tester.getRect(find.byType(DeskField).at(line));
        expect(tester.widget<DeskField>(find.byType(DeskField).at(line)).focusNode!.hasFocus, isTrue);
        expect(field.top, greaterThanOrEqualTo(phone == _lying ? 0 : 47 + 48), reason: '$line');
        expect(field.bottom, lessThanOrEqualTo(phone.height * 0.55), reason: '$line');
        expect(field.width, greaterThan(150), reason: '$line');
        if (line == 2) {
          tester.view.viewInsets = FakeViewPadding.zero;
        }
        await ctx.enter(text);
      }

      expect(ctx.server.to('/Users/Password').single.body, {'CurrentPw': 'old', 'NewPw': 'new'});
      await ctx.finish();
    });
  }

  group('the code of the app', () {
    testWidgets('opens in the browser of a phone', (tester) async {
      final ctx = await _open(tester, 'About Everyfin');
      expect(find.byType(QrView), findsNothing);

      await ctx.fingers.tap(tester.getCenter(find.text('Source code')));
      await ctx.settle();

      expect(ctx.platform.otherApps!.opened.single, Uri.parse('https://github.com/zackpollard/everyfin'));
      await ctx.finish();
    });

    testWidgets('is an address to read where no browser may open any more', (tester) async {
      final ctx = await _open(tester, 'About Everyfin');
      ctx.platform.otherApps = null;

      await ctx.fingers.tap(tester.getCenter(find.text('Source code')));
      await ctx.settle();

      expect(find.text('https://github.com/zackpollard/everyfin'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has a code to scan at a desk', (tester) async {
      final ctx = await _open(tester, 'About Everyfin', window: const Size(1280, 800));

      expect(find.byType(QrView), findsOneWidget);
      expect(find.text('Source code'), findsNothing);
      await ctx.finish();
    });
  });
}
