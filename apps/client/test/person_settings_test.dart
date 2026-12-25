import 'package:client/components/face.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/settings/profile_page.dart';
import 'package:client/screens/settings/settings_page.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'settings_in_hand.dart';

void main() {
  group('the PIN of someone on a phone', () {
    Future<TestContext> openProfile(WidgetTester tester, {String? pin}) async {
      final ctx = await openAllSettings(tester, pin: pin);
      await ctx.tapRow('Profile');
      return ctx;
    }

    Future<void> putAway(TestContext ctx, Duration time) async {
      hideApp(ctx.tester);
      await ctx.tester.pump(time);
      showApp(ctx.tester);
      await ctx.settle();
    }

    testWidgets('is chosen in their profile, and only then can it be asked for each time', (tester) async {
      final ctx = await openProfile(tester);
      expect(find.text('Always ask for my PIN'), findsNothing);
      expect(find.text('Remove PIN'), findsNothing);

      await ctx.tapRow('Set a PIN');
      await ctx.tapDigits('1234');
      await ctx.tapDigits('1234');

      expect(ctx.person.pin, '1234');
      expect(ctx.rows, containsAllInOrder(['Change PIN', 'Always ask for my PIN', 'Remove PIN']));
      await ctx.finish();
    });

    testWidgets('is asked for each time once they want that, and Back does not lead past it', (tester) async {
      final ctx = await openProfile(tester, pin: '1234');
      await putAway(ctx, const Duration(hours: 1));
      expect(find.byType(ProfilePage), findsOneWidget);

      await ctx.tapRow('Always ask for my PIN');
      expect(ctx.detailOf('Always ask for my PIN'), startsWith('On  ·  '));
      await putAway(ctx, lockedReturnLimit);
      expect(find.text('PIN for Zed'), findsOneWidget);
      expect(find.byType(SettingsPage).hitTestable(), findsNothing);
      await ctx.back();
      expect(find.byType(SettingsPage).hitTestable(), findsNothing);

      await ctx.fingers.tap(tester.getCenter(find.byType(Face)));
      await ctx.settle();
      await ctx.tapDigits('1234');
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('has to be entered by whoever wants to be asked no more', (tester) async {
      final ctx = await openProfile(tester, pin: '1234');
      await ctx.tapRow('Always ask for my PIN');
      await ctx.tapRow('Always ask for my PIN');
      await ctx.back();
      expect(ctx.person.isPinAlwaysAsked, isTrue);

      await ctx.tapRow('Always ask for my PIN');
      await ctx.tapDigits('1234');

      expect(ctx.person.isPinAlwaysAsked, isFalse);
      await ctx.finish();
    });

    testWidgets('has to be entered to remove it, and a new one starts with asking as seldom as ever', (tester) async {
      final ctx = await openProfile(tester, pin: '1234');
      await ctx.tapRow('Always ask for my PIN');
      await ctx.tapRow('Remove PIN');
      await ctx.back();
      expect(ctx.person.pin, '1234');

      await ctx.tapRow('Remove PIN');
      await ctx.tapDigits('1234');

      expect((ctx.person.pin, ctx.person.isPinAlwaysAsked), (null, false));
      expect(find.text('Set a PIN'), findsOneWidget);
      await ctx.finish();
    });
  });

  group('the people on a device', () {
    testWidgets('can be asked each time on a phone with several people', (tester) async {
      final ctx = await openAllSettings(tester, hasOthers: true);
      await ctx.tapRow('Profile');
      expect(ctx.detailOf("Always show who's watching"), startsWith('Off  ·  '));

      await ctx.tapRow("Always show who's watching");

      expect(ctx.services.preferences.isAskingWho.value, isTrue);
      await ctx.finish();
    });

    testWidgets('are there with their whole names, also with the largest texts', (tester) async {
      final ctx = await openAllSettings(tester, hasOthers: true, textScale: 2);
      const name = 'Alexandra-Marie';
      final accounts = ctx.services.accounts;
      await accounts.update(accounts.all.value.last, (known) => known.copyWith(userName: name));
      await ctx.tapRow('Profile');
      await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 400));
      await ctx.settle();

      await ctx.tapRow('Manage people');

      expect(find.bySemanticsLabel(name), findsOneWidget, reason: 'without the letter in the circle');
      final words = find.descendant(of: find.widgetWithText(Face, name), matching: find.byType(RichText));
      expect(
        tester.renderObjectList<RenderParagraph>(words).map((text) => text.didExceedMaxLines),
        everyElement(isFalse),
      );
      await ctx.finish();
    });

    testWidgets('has its old words on a TV, and the PIN is where it was', (tester) async {
      final ctx = await openAllSettings(tester, phone: null, hasOthers: true, pin: '1234');
      await ctx.choose('Profile');

      expect(ctx.detailOf('Ask who is watching at the start'), 'On');
      for (final row in ['Change PIN', 'Always ask for my PIN', 'Remove PIN']) {
        expect(find.text(row), findsNothing);
      }
      await ctx.finish();
    });
  });

  for (final (name, phone, isThere) in [('phone', phoneSize, false), ('tablet', tabletSize, true)]) {
    testWidgets('a clock is ${isThere ? '' : 'not '}offered on a $name', (tester) async {
      final ctx = await openAllSettings(tester, phone: phone);
      await ctx.tapRow('Display');

      expect(find.text('Typeface'), findsOneWidget);
      expect(find.text('Clock above the libraries'), isThere ? findsOneWidget : findsNothing);
      await ctx.finish();
    });
  }
}
