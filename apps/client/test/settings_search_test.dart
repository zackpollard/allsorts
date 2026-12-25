import 'package:client/components/desk_field.dart';
import 'package:client/components/setting_list.dart';
import 'package:client/screens/settings/profile_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';
import 'settings_in_hand.dart';

void main() {
  Future<void> search(TestContext ctx, String words) async {
    await ctx.fingers.tap(ctx.tester.getCenter(find.byType(DeskField)));
    await ctx.settle();
    ctx.tester.testTextInput.enterText(words);
    await ctx.settle();
  }

  group('the search in the settings', () {
    testWidgets('finds a page and what is on it, and a tap does what it does there', (tester) async {
      final ctx = await openAllSettings(tester);
      expect(ctx.rows.first, 'Profile');
      expect(ctx.server.to('/Localization/Cultures'), isEmpty, reason: 'nobody sees a language yet');
      expectTargets(tester);

      await search(ctx, 'subt');
      expect(ctx.rows.take(3), ['Subtitles', 'Show subtitles', 'Preferred subtitle language']);
      expect(ctx.rows, contains('Background'), reason: 'its page has the name');
      expect(ctx.server.to('/Localization/Cultures'), hasLength(1));

      await search(ctx, 'bold');
      expect(ctx.rows, ['Bold']);
      final before = ctx.session.preferences.isSubtitleBold.value;
      expect(ctx.detailOf('Bold'), 'Subtitles  ·  ${before ? 'On' : 'Off'}');
      await ctx.tapRow('Bold');

      expect(ctx.session.preferences.isSubtitleBold.value, !before);
      expect(ctx.detailOf('Bold'), 'Subtitles  ·  ${before ? 'Off' : 'On'}');
      await ctx.finish();
    });

    testWidgets('leads to a page and back to what was found, also from one page into another', (tester) async {
      final ctx = await openAllSettings(tester);
      await search(ctx, 'profile');
      await ctx.tapRow('Profile');
      expect(find.byType(ProfilePage), findsOneWidget);
      await ctx.back();
      expect(ctx.rows.first, 'Profile');

      await search(ctx, 'credits');
      expect(ctx.detailOf('Credits'), startsWith('Skipping parts of a video  ·  '));
      await search(ctx, 'server speed');
      await ctx.tapRow('Speed');

      expect(find.text('Add another address'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says when there is nothing, and shows all pages again once it is empty', (tester) async {
      final ctx = await openAllSettings(tester);
      await search(ctx, 'zzz');
      expect(find.text('Nothing found for "zzz"'), findsOneWidget);
      expect(ctx.rows, isEmpty);

      await search(ctx, ' ');

      expect(ctx.rows.first, 'Profile');
      expect(find.textContaining('Nothing found'), findsNothing);
      await ctx.finish();
    });

    testWidgets('has all it found above the keyboard, which goes when a finger scrolls', (tester) async {
      final ctx = await openAllSettings(tester);
      await search(ctx, 'subt');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await ctx.settle();
      expect(tester.getRect(find.byType(SettingList)).bottom, lessThanOrEqualTo(844 - 300));
      expect(tester.testTextInput.isVisible, isTrue);

      await ctx.fingers.pull(const Offset(200, 500), const Offset(200, 380));
      await ctx.settle();

      expect(tester.testTextInput.isVisible, isFalse);
      await ctx.finish();
    });

    testWidgets('leaves a list that was scrolled where it is, when the keyboard goes and when something is tapped', (
      tester,
    ) async {
      final ctx = await openAllSettings(tester, phone: const Size(360, 640));
      await search(ctx, 'episode');
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await ctx.settle();
      const label = 'Play the next episode by itself';
      await ctx.fingers.pull(const Offset(200, 370), const Offset(200, 270));
      await ctx.settle();
      final place = tester.getRect(ctx.rowOf(label));

      tester.view.viewInsets = FakeViewPadding.zero;
      await ctx.settle();
      expect(tester.getRect(ctx.rowOf(label)), place);
      await ctx.tapRow(label);

      expect(ctx.detailOf(label), endsWith('Off'));
      expect(tester.getRect(ctx.rowOf(label)), place);
      await ctx.finish();
    });

    for (final (name, phone, first, words) in [
      ('all pages', const Size(360, 640), '', ['p', 'pl', 'pla']),
      ('what was found', phoneSize, 'playback', ['p', 'pl', 'sub']),
    ]) {
      testWidgets('begins at its field again when other words are typed after $name was looked through', (
        tester,
      ) async {
        final ctx = await openAllSettings(tester, phone: phone);
        final field = tester.getRect(find.byType(DeskField));
        await search(ctx, first);
        final (low, high) = (Offset(200, phone.height - 280), const Offset(200, 160));
        await ctx.fingers.pull(low, high);
        await ctx.settle();
        await ctx.fingers.pull(high, low + const Offset(0, 100));
        await ctx.settle();
        expect(tester.getRect(find.byType(DeskField)), field);
        tester.view.viewInsets = FakeViewPadding(bottom: phone.height * 0.4);

        for (final typed in words) {
          await ctx.fingers.tap(field.center);
          tester.testTextInput.enterText(typed);
          for (var frame = 0; frame < 5; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(tester.getRect(find.byType(DeskField)), field, reason: '$typed, frame $frame');
          }
          expect(
            ctx.rows.first,
            typed == 'sub'
                ? 'Subtitles'
                : typed == 'p'
                ? 'Profile'
                : 'Playback',
          );
        }
        await ctx.finish();
      });
    }

    testWidgets('begins at its field again when a setting that was found was changed before', (tester) async {
      final ctx = await openAllSettings(tester);
      final field = tester.getRect(find.byType(DeskField));
      await search(ctx, 'playback');
      await ctx.tapRow('Offer the next episode before the end');

      await search(ctx, 'pl');

      expect(find.byType(DeskField), findsOneWidget);
      expect(tester.getRect(find.byType(DeskField)), field);
      await ctx.finish();
    });

    testWidgets('shows the same lines when the phone is turned and texts are so large that they go on anew', (
      tester,
    ) async {
      final ctx = await openAllSettings(tester, textScale: 2);
      await search(ctx, 'e');
      for (var i = 0; i < 3; i++) {
        await ctx.fingers.pull(const Offset(200, 600), const Offset(200, 200));
      }
      await ctx.settle();
      final label = ctx.rows.first;

      tester.view.physicalSize = phoneSize.flipped;
      await ctx.settle();

      expect(ctx.rows, contains(label));
      await ctx.finish();
    });

    testWidgets('begins at its first line for keys that were on others before', (tester) async {
      final ctx = await openAllSettings(tester, phone: tabletSize);
      ctx.services.hands!.useKeys();
      await ctx.settle();
      await ctx.press([up]);
      tester.testTextInput.enterText('playback');
      await ctx.settle();
      await ctx.press([down, down, up, up]);

      tester.testTextInput.enterText('p');
      await ctx.settle();
      expect(ctx.rows.take(2), ['Profile', 'Playback']);
      await ctx.press([down]);

      expect(ctx.isHighlighted('Profile'), isTrue);
      await ctx.finish();
    });

    testWidgets('is there for keys above the first page', (tester) async {
      final ctx = await openAllSettings(tester, phone: tabletSize);
      ctx.services.hands!.useKeys();
      await ctx.settle();
      expect(ctx.isHighlighted('Profile'), isTrue);

      await ctx.press([up]);
      tester.testTextInput.enterText('typeface');
      await ctx.settle();
      await ctx.press([down]);

      expect(ctx.isHighlighted('Typeface'), isTrue);
      await ctx.finish();
    });

    testWidgets('offers nothing that someone may not change', (tester) async {
      final ctx = await openAllSettings(tester, canChange: false);
      await search(ctx, 'password');

      expect(ctx.rows, isEmpty);
      await ctx.finish();
    });

    testWidgets('is no way around a PIN', (tester) async {
      final ctx = await openAllSettings(tester, pin: '1234');
      await search(ctx, 'always');
      await ctx.tapRow('Always ask for my PIN');
      expect(ctx.person.isPinAlwaysAsked, isTrue);

      await ctx.tapRow('Always ask for my PIN');
      expect(find.text('PIN for Zed'), findsOneWidget);
      await ctx.tapDigits('9999');
      await ctx.back();

      expect(ctx.person.isPinAlwaysAsked, isTrue);
      await ctx.finish();
    });

    for (final (name, window) in [('on a TV', null), ('at a desk', const Size(1280, 800))]) {
      testWidgets('is not there $name', (tester) async {
        final ctx = await openAllSettings(tester, phone: null, window: window);

        expect(find.text('Profile'), findsOneWidget);
        expect(find.byType(DeskField), findsNothing);
        await ctx.finish();
      });
    }
  });
}
