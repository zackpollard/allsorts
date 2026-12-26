import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/components/way_back.dart';
import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/music/now_playing_screen.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'language_files.dart';
import 'music_server.dart';

ReadingPreferences _newWishes({
  String language = '',
  ClockFormat clock = ClockFormat.automatic,
  DateOrder dates = DateOrder.automatic,
}) => ReadingPreferences(MemoryStore(), 'zed')
  ..language.value = language
  ..clock.value = clock
  ..dates.value = dates;

void main() {
  setUpAll(useTestLanguages);

  group('texts', () {
    testWidgets('come in the language of the TV, unless someone chose another', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('da', 'DK');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);

      await loadStrings();
      expect(t('home'), 'Hjem');
      await loadStrings(_newWishes(language: 'en'));

      expect(t('home'), 'Home');
    });

    testWidgets('are English where the language has none', (tester) async {
      await loadStrings(_newWishes(language: 'da'));

      expect(t('sign_in_title', {'server': 'Hjemme'}), 'Sign in to Hjemme');
      expect(plural('apples', 5), '5 æbler');
    });

    testWidgets('are English on a TV in a language we do not have', (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('fi', 'FI');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);

      await loadStrings();

      expect(t('home'), 'Home');
    });

    testWidgets('are there without a detour, however many there are', (tester) async {
      var isThere = false;

      unawaited(loadStrings(_newWishes(language: 'ar')).then((_) => isThere = true));
      await tester.pump();

      expect(isThere, isTrue);
    });

    testWidgets('use the forms a language has', (tester) async {
      await loadStrings(_newWishes(language: 'ar'));

      expect(plural('apples', 2), 'تفاحتان');
      expect(plural('apples', 1), '1 apple');
    });
  });

  group('the device', () {
    setUp(() => addTearDown(() => thisDevice = DeviceKind.other));

    for (final (device, language, name, hint) in [
      (DeviceKind.tv, 'en', 'This TV', 'Hold OK on anything to add it to your favourites'),
      (DeviceKind.computer, 'en', 'This computer', 'Right-click anything to add it to your favourites'),
      (DeviceKind.phone, 'en', 'This phone', 'Press and hold anything to add it to your favourites'),
      (DeviceKind.tablet, 'en', 'This tablet', 'Press and hold anything to add it to your favourites'),
      (DeviceKind.other, 'en', 'This device', 'Press and hold anything to add it to your favourites'),
      // It has no wording for a TV, and no word for any of them.
      (DeviceKind.tv, 'da', 'Denne TV', 'Hold nede'),
      (DeviceKind.computer, 'da', 'Denne computer', 'Højreklik'),
    ]) {
      testWidgets('has its own words in $language: $name', (tester) async {
        thisDevice = device;

        await loadStrings(_newWishes(language: language));

        expect((t('this_device'), t('favorites_hint')), (name, hint));
      });
    }

    /// These are about television, or the label of a button.
    const always = {
      'about_airs',
      'films_and_tv',
      'live_tv_opens_on',
      'new_version_permit_fire_tv',
      'ok',
      'on_tv',
      'sign_in_tv',
    };

    for (final (device, foreign) in [
      // What Escape does is not for a text to promise: in full screen it only brings the window back at first.
      (DeviceKind.computer, RegExp(r'\b(TV|[Rr]emote|OK|[Pp]hoto of|[Tt]ap|[Pp]ress and hold|Esc(ape)?)\b|\{device\}')),
      for (final inHand in [DeviceKind.phone, DeviceKind.tablet, DeviceKind.other])
        (inHand, RegExp(r'\b(TV|[Rr]emote|OK|[Cc]lick|Esc(ape)?)\b|(,| and) Enter\b|\{device\}')),
    ]) {
      testWidgets('is never taken for another one: ${device.name}', (tester) async {
        thisDevice = device;

        await loadStrings(_newWishes(language: 'en'));

        expect({
          for (final MapEntry(:key, value: text) in reading.value.texts.entries)
            if (!DeviceKind.values.any((kind) => key.endsWith('_on_${kind.name}')) &&
                !always.contains(key) &&
                foreign.hasMatch(text))
              key: text,
        }, isEmpty);
      });
    }
  });

  group('dates, times and numbers', () {
    final moment = DateTime(2026, 12, 22, 20, 5);
    for (final (country, wishes, time, date, day) in [
      ('GB', _newWishes(), '20:05', '22 December 2026', 'Tuesday 22 December'),
      ('US', _newWishes(), '8:05 pm', 'December 22, 2026', 'Tuesday, December 22'),
      ('US', _newWishes(clock: ClockFormat.hours24), '20:05', 'December 22, 2026', 'Tuesday, December 22'),
      ('GB', _newWishes(clock: ClockFormat.hours12), '8:05 pm', '22 December 2026', 'Tuesday 22 December'),
      ('US', _newWishes(dates: DateOrder.dayFirst), '8:05 pm', '22 December 2026', 'Tuesday, December 22'),
      ('GB', _newWishes(dates: DateOrder.yearFirst), '20:05', '2026 December 22', 'Tuesday December 22'),
    ]) {
      testWidgets('are written as $date at $time', (tester) async {
        tester.platformDispatcher.localeTestValue = Locale('en', country);
        addTearDown(tester.platformDispatcher.clearLocaleTestValue);

        await loadStrings(wishes);

        expect((formatTime(moment), formatDate(moment)), (time, date));
        expect(formatDay(moment), wishes.dates.value == DateOrder.dayFirst ? 'Tuesday 22 December' : day);
      });
    }

    testWidgets('call midnight and noon twelve on a clock of twelve hours', (tester) async {
      await loadStrings(_newWishes(clock: ClockFormat.hours12));

      expect(formatTime(DateTime(2026, 1, 1)), '12:00 am');
      expect(formatTime(DateTime(2026, 1, 1, 12, 30)), '12:30 pm');
    });

    testWidgets('follow the language', (tester) async {
      await loadStrings(_newWishes(language: 'da'));

      expect(formatNumber(1234567), '1.234.567');
      expect(formatNumber(7.25, decimals: 1), '7,3');
      expect(formatDate(moment), '22. december 2026');
    });
  });

  testWidgets('the screens start over in another language, and the one who reads it decides', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    expect(find.text('Home'), findsOneWidget);

    final account = ctx.services.accounts.active.value!;
    await ctx.services.accounts.activate(null);
    ReadingPreferences(ctx.platform.store, account.id).language.value = 'da';
    await ctx.services.accounts.activate(account);
    await ctx.settle();
    expect(find.text('Hjem'), findsOneWidget);
    await ctx.services.accounts.activate(null);
    await ctx.settle();

    expect(find.text("Who's watching?"), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a message nobody has read is still there after the screens start over', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    ctx.socket.emit(SessionMessageType.generalCommand, {
      'Name': 'DisplayMessage',
      'Arguments': {'Text': 'Dinner is ready'},
    });
    await ctx.settle();

    await tester.runAsync(() => loadStrings(_newWishes(language: 'da')));
    await ctx.settle();
    expect(find.text('Hjem'), findsOneWidget);
    expect(find.text('Dinner is ready'), findsOneWidget);
    await ctx.press([select]);

    expect(find.text('Dinner is ready'), findsNothing);
    await ctx.finish();
  });

  testWidgets('a language read from the right mirrors the screen and the remote', (tester) async {
    final ctx = TestContext(tester, const {});
    ReadingPreferences(ctx.platform.store, 's1/u1').language.value = 'ar';
    await ctx.start();
    await tester.runAsync(() => loadStrings(ctx.services.readingOf(ctx.services.accounts.active.value)));
    await ctx.settle();
    double middle(String name) => tester.getCenter(find.text(name).last).dx;

    await ctx.press([down]);
    expect(middle('Film 1'), greaterThan(middle('Film 2')));
    await ctx.shoot('right_to_left');
    await ctx.press([left, left, right, select]);

    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen)).itemId, 'm2');
    await ctx.shoot('right_to_left_details');
    await ctx.finish();
  });

  testWidgets('what plays runs from the left in a language read from the right, with the way back there', (
    tester,
  ) async {
    final ctx = TestContext(tester, MusicServer(songs: 3).all());
    ReadingPreferences(ctx.platform.store, 's1/u1').language.value = 'ar';
    await ctx.start(phone: const Size(390, 844));
    await tester.runAsync(() => loadStrings(ctx.services.readingOf(ctx.services.accounts.active.value)));
    await ctx.settle();
    await ctx.playSongs(3);

    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(tester.getCenter(find.byType(BackArrow).last).dx, lessThan(60));
    await ctx.finish();
  });

  testWidgets('our keyboard keeps its order in a language read from the right', (tester) async {
    final ctx = TestContext(tester, const {});
    ReadingPreferences(ctx.platform.store, 's1/u1').language.value = 'ar';
    await ctx.start();
    await tester.runAsync(() => loadStrings(ctx.services.readingOf(ctx.services.accounts.active.value)));
    await ctx.settle();
    // Search stands before home, which is on its right here.
    await ctx.press([up, right, select]);
    expect(tester.getCenter(find.text('a')).dx, lessThan(tester.getCenter(find.text('b')).dx));

    await ctx.press([right, select]);
    expect(ctx.server.to('/Items').last.uri.queryParameters['searchTerm'], 'b');
    await ctx.press([left, left]);
    await ctx.shoot('right_to_left_search');
    await ctx.press([select]);

    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.finish();
  });

  group('the languages that come with the app', () {
    Map<String, Object?> read(String name) =>
        jsonDecode(File('assets/i18n/$name.json').readAsStringSync()) as Map<String, Object?>;
    final files = {
      for (final file in Directory('assets/i18n').listSync()) file.uri.pathSegments.last.replaceFirst('.json', ''),
    }..remove('languages');

    test('are all listed with their names', () {
      expect(read('languages').keys.toSet(), files);
    });

    for (final language in files) {
      test('$language has only texts and values that English has', () {
        Set<String?> values(Object? text) =>
            RegExp(r'\{\w+\}').allMatches(text! as String).map((match) => match[0]).toSet();
        final english = read(fallbackLanguage);
        String withoutDevice(String key) => key.replaceFirst(RegExp(r'_on_(tv|computer)$'), '');
        String base(String key) => key.replaceFirst(RegExp('_(zero|one|two|few|many)\$'), '_other');

        for (final MapEntry(:key, value: text) in read(language).entries) {
          final known = english[withoutDevice(key)] ?? english[base(withoutDevice(key))];
          expect(known, isNotNull, reason: key);
          expect({...values(known), '{device}'}, containsAll(values(text)), reason: key);
        }
      });
    }
  });
}
