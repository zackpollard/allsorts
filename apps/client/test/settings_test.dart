import 'dart:async';

import 'package:client/components/artwork_image.dart';
import 'package:client/components/desk_text.dart';
import 'package:client/components/digit_pad.dart';
import 'package:client/licences.dart';
import 'package:client/platform/tizen/tizen_platform.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/people_screen.dart';
import 'package:client/screens/player/playback_info.dart';
import 'package:client/screens/settings/approve_device_screen.dart';
import 'package:client/screens/settings/profile_page.dart';
import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';

Map<String, Object?> _newPerson({bool canChange = true, bool isAdministrator = false, String? picture}) => {
  'Id': 'u1',
  'Name': 'Zed',
  'PrimaryImageTag': ?picture,
  'Policy': {'EnableUserPreferenceAccess': canChange, 'IsAdministrator': isAdministrator},
  'Configuration': {'DisplayMissingEpisodes': false},
};

/// Opens a page of the settings by the name it has there.
Future<TestContext> _open(WidgetTester tester, String page, Map<String, Object?> answers, {Size? window}) async {
  final ctx = TestContext(tester, {'GET /Users/Me': _newPerson(), ...answers});
  await ctx.start(window: window);
  await ctx.openSettings(page);
  return ctx;
}

void main() {
  group('the profile', () {
    testWidgets('hides what someone may not change', (tester) async {
      final ctx = await _open(tester, 'Profile', {'GET /Users/Me': _newPerson(canChange: false, picture: 'x')});

      expect(find.text('Zed'), findsOneWidget);
      expect(find.text('Sign in another device'), findsOneWidget);
      for (final row in ['Change password', 'Remove password', 'Remove picture', 'Sign out on other devices']) {
        expect(find.text(row), findsNothing);
      }
      await ctx.finish();
    });

    testWidgets('does not let an administrator go without a password', (tester) async {
      final ctx = await _open(tester, 'Profile', {
        'GET /Users/Me': _newPerson(isAdministrator: true),
        'POST /Users/Password': 204,
      });
      expect(find.text('Remove password'), findsNothing);

      await ctx.choose('Change password');
      await ctx.enter('old');
      await ctx.enter('');

      expect(find.text('An administrator needs a password.'), findsOneWidget);
      expect(ctx.server.to('/Users/Password'), isEmpty);
      await ctx.finish();
    });

    testWidgets('changes a password, and asks again for what was mistyped', (tester) async {
      final ctx = await _open(tester, 'Profile', {'POST /Users/Password': 403});

      await ctx.choose('Change password');
      await ctx.enter('odl');
      await ctx.enter('new');
      await ctx.enter('nwe');
      expect(find.text('Those two were not the same. Try once more.'), findsOneWidget);
      await ctx.enter('new');
      await ctx.enter('new');
      expect(find.text("That wasn't your password. Try once more."), findsOneWidget);
      ctx.server.answers['POST /Users/Password'] = 204;
      await ctx.enter('old');

      expect(find.text('Your password was changed'), findsOneWidget);
      expect(ctx.server.to('/Users/Password').last.body, {'CurrentPw': 'old', 'NewPw': 'new'});
      await ctx.press([select]);
      expect(find.byType(ProfilePage), findsOneWidget);
      expect(ctx.isHighlighted('Change password'), isTrue);
      await ctx.finish();
    });

    testWidgets('stops anywhere with Back', (tester) async {
      final ctx = await _open(tester, 'Profile', {'POST /Users/Password': 204});

      await ctx.choose('Change password');
      await ctx.enter('old');
      await ctx.enter('new');
      await ctx.back();

      expect(find.byType(ProfilePage), findsOneWidget);
      expect(ctx.server.to('/Users/Password'), isEmpty);
      await ctx.finish();
    });

    group('at a desk', () {
      /// The page with the old password, the new one, and the new one once more.
      Future<TestContext> openPasswords(WidgetTester tester, Map<String, Object?> answers) async {
        final ctx = await _open(tester, 'Profile', answers, window: const Size(1280, 800));
        await ctx.choose('Change password');
        return ctx;
      }

      /// What stands beside the name of a line.
      Finder beside(String line, String text) => find.descendant(
        of: find.ancestor(of: find.text(line), matching: find.byType(Row)).first,
        matching: find.text(text),
      );

      /// What is typed in the line someone is in.
      String readLine() => DeskText.inUse!.textEditingValue.text;

      testWidgets('changes a password on one page', (tester) async {
        final ctx = await openPasswords(tester, {'POST /Users/Password': 204});

        await ctx.enter('old');
        await ctx.enter('new');
        await ctx.enter('new');

        expect(find.text('Your password was changed'), findsOneWidget);
        expect(ctx.server.to('/Users/Password').single.body, {'CurrentPw': 'old', 'NewPw': 'new'});
        await ctx.press([select]);
        expect(ctx.isHighlighted('Change password'), isTrue);
        await ctx.finish();
      });

      testWidgets('says what is wrong beside the line it is about, and keeps the rest', (tester) async {
        final ctx = await openPasswords(tester, {'POST /Users/Password': 403});

        await ctx.enter('odl');
        await ctx.enter('new');
        await ctx.enter('nwe');
        const different = 'Those two were not the same. Try once more.';
        expect(beside('New password once more', different), findsOneWidget);
        expect(readLine(), 'nwe');
        expect(ctx.server.to('/Users/Password'), isEmpty);
        await ctx.shoot('passwords_different');

        await ctx.enter('new');
        const wrong = "That wasn't your password. Try once more.";
        expect(find.text(different), findsNothing);
        expect(beside('Your current password', wrong), findsOneWidget);
        expect(readLine(), 'odl');

        ctx.server.answers['POST /Users/Password'] = 204;
        await ctx.type('old');
        expect(find.text(wrong), findsNothing);
        await ctx.press([enterKey, enterKey, enterKey]);
        expect(ctx.server.to('/Users/Password').last.body, {'CurrentPw': 'old', 'NewPw': 'new'});
        expect(find.text('Your password was changed'), findsOneWidget);
        await ctx.finish();
      });

      testWidgets('never takes a password away with Enter alone', (tester) async {
        final ctx = await openPasswords(tester, {'POST /Users/Password': 204});

        await ctx.enter('old');
        await ctx.press([enterKey, enterKey]);

        expect(beside('New password', 'Enter a new one. To have none, choose Remove password.'), findsOneWidget);
        expect(ctx.server.to('/Users/Password'), isEmpty);
        await ctx.finish();
      });

      testWidgets('tells an administrator that they need one', (tester) async {
        final ctx = await openPasswords(tester, {
          'GET /Users/Me': _newPerson(isAdministrator: true),
          'POST /Users/Password': 204,
        });

        await ctx.press([enterKey, enterKey, enterKey]);

        expect(beside('New password', 'An administrator needs a password.'), findsOneWidget);
        expect(ctx.server.to('/Users/Password'), isEmpty);
        await ctx.finish();
      });

      testWidgets('stays when the server is out of reach', (tester) async {
        final ctx = await openPasswords(tester, {'POST /Users/Password': const ServerUnreachable('')});

        await ctx.enter('old');
        await ctx.enter('new');
        await ctx.enter('new');
        expect(find.text("Can't reach your server"), findsOneWidget);
        expect(readLine(), 'new');
        await ctx.shoot('passwords_unreachable');

        ctx.server.answers['POST /Users/Password'] = 204;
        await ctx.press([enterKey]);
        expect(find.text('Your password was changed'), findsOneWidget);
        await ctx.finish();
      });
    });

    testWidgets('signs out other devices with the password it already has', (tester) async {
      final ctx = await _open(tester, 'Profile', {'POST /Users/Password': 204});

      await ctx.choose('Sign out on other devices');
      await ctx.enter('same');

      expect(ctx.server.to('/Users/Password').single.body, {'CurrentPw': 'same', 'NewPw': 'same'});
      expect(find.text('You are signed out everywhere else'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says so when the server is out of reach', (tester) async {
      final ctx = await _open(tester, 'Profile', {'POST /Users/Password': const ServerUnreachable('')});

      await ctx.choose('Sign out on other devices');
      await ctx.enter('same');

      expect(find.text("Can't reach your server"), findsOneWidget);
      await ctx.press([select]);
      expect(find.byType(ProfilePage), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('removes a picture only after asking, and the row with it', (tester) async {
      final ctx = await _open(tester, 'Profile', {'GET /Users/Me': _newPerson(picture: 'x'), 'DELETE /UserImage': 204});

      await ctx.choose('Remove picture');
      await ctx.press([select]);
      expect(ctx.server.to('/UserImage').where((request) => request.method == 'DELETE'), isEmpty);
      ctx.server.answers['GET /Users/Me'] = _newPerson();
      await ctx.press([select, right, select]);

      expect(ctx.server.to('/UserImage').where((request) => request.method == 'DELETE'), hasLength(1));
      expect(find.text('Remove picture'), findsNothing);
      expect(ctx.services.accounts.all.value.single.imageTag, isNull);
      await ctx.press([down]);
      expect(find.byType(ProfilePage), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('signs out after asking', (tester) async {
      final ctx = await _open(tester, 'Profile', {'POST /Sessions/Logout': 204});

      await ctx.choose('Sign out');
      await ctx.back();
      expect(ctx.services.accounts.active.value, isNotNull);
      await ctx.press([select, select]);

      expect(ctx.services.accounts.all.value, isEmpty);
      await ctx.finish();
    });

    testWidgets('signs out once the server knows how far they listened', (tester) async {
      final ctx = TestContext(tester, {
        'GET /Users/Me': _newPerson(),
        'GET /Items/s1': newSong(1),
        'POST /Items/s1/PlaybackInfo': {'MediaSources': newSong(1)['MediaSources']},
        'POST /Sessions/Logout': 204,
      });
      await ctx.start();
      await ctx.playSongs(1);
      await ctx.back();
      await ctx.openSettings('Profile');

      await ctx.choose('Sign out');
      await ctx.press([select]);

      final paths = [for (final request in ctx.server.requests) request.uri.path];
      expect(paths, contains('/Sessions/Logout'));
      expect(paths.indexOf('/Sessions/Playing/Stopped'), inExclusiveRange(0, paths.indexOf('/Sessions/Logout')));
      await ctx.finish();
    });

    testWidgets('leads to the people on this TV', (tester) async {
      final ctx = await _open(tester, 'Profile', const {});

      await ctx.choose('Manage people');

      expect(find.byType(PeopleScreen), findsOneWidget);
      await ctx.finish();
    });
  });

  group('signing in another device', () {
    testWidgets('takes its code and says who it is for', (tester) async {
      final ctx = await _open(tester, 'Profile', {
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Authorize': 404,
      });
      await ctx.choose('Sign in another device');

      await ctx.type('12x3456');
      expect(find.text("That code doesn't work. A new one may be shown by now"), findsOneWidget);
      ctx.server.answers['POST /QuickConnect/Authorize'] = (ApiRequest _) => true;
      await ctx.type('654321');

      expect(ctx.server.to('/QuickConnect/Authorize').map((request) => request.uri.queryParameters), [
        {'code': '123456', 'userId': 'u1'},
        {'code': '654321', 'userId': 'u1'},
      ]);
      expect(find.text('The other device is signing in as Zed.'), findsOneWidget);
      await ctx.press([select]);
      expect(find.byType(ProfilePage), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('lets only an administrator choose someone else', (tester) async {
      final ctx = await _open(tester, 'Profile', {
        'GET /Users/Me': _newPerson(isAdministrator: true),
        'GET /QuickConnect/Enabled': true,
        'POST /QuickConnect/Authorize': (ApiRequest _) => true,
        'GET /Users': [
          {'Id': 'u2', 'Name': 'Amy'},
          {'Id': 'u1', 'Name': 'Zed'},
        ],
      });
      await ctx.choose('Sign in another device');

      await ctx.press([down, down, down, down, select, up, select]);
      expect(find.text('For Amy'), findsOneWidget);
      await ctx.press([up]);
      await ctx.type('123456');

      expect(ctx.server.to('/QuickConnect/Authorize').single.uri.queryParameters['userId'], 'u2');
      await ctx.finish();
    });

    testWidgets('explains a server without Quick Connect', (tester) async {
      final ctx = await _open(tester, 'Profile', {'GET /QuickConnect/Enabled': (ApiRequest _) => false});

      await ctx.choose('Sign in another device');

      expect(find.text('Quick Connect is turned off'), findsOneWidget);
      expect(find.byType(ApproveDeviceScreen), findsNothing);
      await ctx.finish();
    });
  });

  group('signing in a TV from a phone', () {
    for (final (name, phone, edges, textScale) in [
      ('upright', const Size(390, 844), const EdgeInsets.only(top: 47, bottom: 34), 1.0),
      ('small', const Size(360, 640), const EdgeInsets.only(top: 24, bottom: 24), 1.0),
      ('on its side', const Size(844, 390), const EdgeInsets.only(left: 59, right: 59, bottom: 21), 1.0),
      ('with the largest texts', const Size(390, 844), const EdgeInsets.only(top: 47, bottom: 34), 2.0),
      ('small, below a camera', const Size(360, 640), const EdgeInsets.only(top: 47, bottom: 34), 1.0),
      ('small, with larger texts', const Size(360, 640), const EdgeInsets.only(top: 24, bottom: 24), 1.3),
      ('small, with the largest texts', const Size(360, 640), const EdgeInsets.only(top: 24, bottom: 24), 2.0),
      ('a small iPhone with larger texts', const Size(375, 667), const EdgeInsets.only(top: 20), 1.3),
    ]) {
      testWidgets('is six taps on keys that are all in sight: $name', (tester) async {
        final ctx = TestContext(tester, {
          'GET /Users/Me': _newPerson(),
          'GET /QuickConnect/Enabled': true,
          'POST /QuickConnect/Authorize': 404,
        });
        await ctx.start(phone: phone, edges: edges, textScale: textScale);
        unawaited(openDeviceApproval(tester.element(find.byType(HomeShell))));
        await ctx.settle();
        final pad = find.byType(DigitPad);
        final place = tester.getRect(pad);
        expect(place.top, greaterThanOrEqualTo(edges.top));
        expect(place.bottom, lessThanOrEqualTo(phone.height - edges.bottom));
        expectTargets(tester);

        Future<void> tap(String digits) async {
          for (final digit in digits.split('')) {
            await ctx.fingers.tap(tester.getCenter(find.descendant(of: pad, matching: find.text(digit))));
          }
          await ctx.settle();
        }

        await tap('123456');
        expect(find.text("That code doesn't work. A new one may be shown by now"), findsOneWidget);
        ctx.server.answers['POST /QuickConnect/Authorize'] = (ApiRequest _) => true;
        await tap('654');
        tester.view.physicalSize = phone.flipped;
        await ctx.settle();
        await tap('321');

        expect(ctx.server.to('/QuickConnect/Authorize').last.uri.queryParameters['code'], '654321');
        expect(find.text('The other device is signing in as Zed.'), findsOneWidget);
        await ctx.finish();
      });
    }
  });

  group('the display', () {
    testWidgets('asks where a TV is that has lost the time', (tester) async {
      final ctx = TestContext(tester, {'GET /Users/Me': _newPerson()});
      ctx.platform.clock.hasTimeZone = false;
      await ctx.start();
      await ctx.openSettings('Display');

      await ctx.choose('Time zone');
      await ctx.shoot('time_zones');
      await ctx.press([down, select]);

      expect(find.text('Honolulu'), findsOneWidget);
      expect(ctx.platform.clock.timeZone, timeZones['honolulu']);
      expect(ctx.services.preferences.timeZone.value, 'honolulu');
      await ctx.shoot('time_zone');
      await ctx.finish();
    });

    testWidgets('does not bother anyone else with it', (tester) async {
      final ctx = await _open(tester, 'Display', const {});

      expect(find.text('Dates'), findsOneWidget);
      expect(find.text('Time zone'), findsNothing);
      await ctx.finish();
    });

    testWidgets('does not ask where that would change nothing', (tester) async {
      final ctx = TestContext(tester, {'GET /Users/Me': _newPerson()});
      ctx.platform.clock
        ..hasTimeZone = false
        ..canSetTimeZone = false;
      await ctx.start();
      await ctx.openSettings('Display');

      expect(find.text('Dates'), findsOneWidget);
      expect(find.text('Time zone'), findsNothing);
      await ctx.finish();
    });

    testWidgets('keeps settings of the account from those who may not change it', (tester) async {
      final ctx = await _open(tester, 'Display', {'GET /Users/Me': _newPerson(canChange: false)});

      expect(find.text("Show episodes you don't have"), findsNothing);
      expect(find.text('Clock above the libraries'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('sends the missing episodes to the server', (tester) async {
      final ctx = await _open(tester, 'Display', {'POST /Users/Configuration': 204});

      await ctx.choose("Show episodes you don't have");

      expect(ctx.server.to('/Users/Configuration').single.body, {'DisplayMissingEpisodes': true});
      await ctx.finish();
    });

    testWidgets('shows times and dates the way they will look', (tester) async {
      final ctx = await _open(tester, 'Display', const {});

      await ctx.choose('Time');
      expect(find.text('18:30'), findsOneWidget);
      await ctx.press([down, down, select]);

      expect(find.text('6:30 pm'), findsOneWidget);
      expect(ReadingPreferences(ctx.platform.store, 's1/u1').clock.value, ClockFormat.hours12);
      await ctx.finish();
    });

    testWidgets('takes the pictures from behind the pages', (tester) async {
      final ctx = TestContext(tester, {
        'GET /UserItems/Resume': newPage([
          newFilm(
            1,
            extra: {
              'BackdropImageTags': ['b1'],
            },
          ),
        ]),
      });
      await ctx.start();
      bool hasBackdrop() =>
          tester.widgetList<ArtworkImage>(find.byType(ArtworkImage)).any((image) => image.width > 900);
      expect(hasBackdrop(), isTrue);

      await ctx.press([up, right, right, right, down]);
      await ctx.choose('Display');
      await ctx.choose('Pictures behind the pages');
      await ctx.back();
      await ctx.back();
      await ctx.press([left, left, left, down]);

      expect(find.text('Continue watching'), findsOneWidget);
      expect(hasBackdrop(), isFalse);
      await ctx.finish();
    });
  });

  testWidgets('an episode under Continue watching gives nothing away unless asked to', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Users/Me': _newPerson(),
      'GET /UserItems/Resume': newPage([
        {
          'Id': 'e1',
          'Name': 'The end',
          'Type': 'Episode',
          'ImageTags': {'Primary': 'own'},
          'ParentThumbItemId': 's1',
          'ParentThumbImageTag': 'series',
        },
      ]),
    });
    await ctx.start();
    Set<String?> tags() => {
      for (final image in tester.widgetList<ArtworkImage>(find.byType(ArtworkImage)))
        if (image.width < 900) image.artwork?.tag,
    };
    expect(tags(), contains('series'));
    expect(tags(), isNot(contains('own')));

    ctx.server.answers['GET /DisplayPreferences/usersettings'] = {
      'CustomPrefs': {'useEpisodeImagesInNextUpAndResume': 'true'},
    };
    await ctx.services.accounts.activate(null);
    await ctx.settle();
    await ctx.press([select]);

    expect(tags(), contains('own'));
    await ctx.finish();
  });

  group('the server', () {
    const info = {'Id': 's1', 'ServerName': 'Home', 'Version': '12.4.0', 'StartupWizardCompleted': true};
    const answers = {
      'GET /System/Info/Public': info,
      'GET /System/Endpoint': {'IsInNetwork': true},
    };

    testWidgets('says what it is and how fast the way there is', (tester) async {
      final ctx = await _open(tester, 'Server', {...answers, 'GET /Playback/BitrateTest': 204});
      expect(find.text('Jellyfin 12.4.0 · On your home network'), findsOneWidget);
      await ctx.shoot('server');

      await ctx.choose('Speed');

      expect(find.textContaining('bps'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says so when it does not answer', (tester) async {
      final ctx = await _open(tester, 'Server', {
        'GET /System/Info/Public': const ServerUnreachable(''),
        'GET /Playback/BitrateTest': const ServerUnreachable(''),
      });

      await ctx.choose('Speed');

      expect(find.text("Can't reach your server"), findsNWidgets(2));
      await ctx.finish();
    });

    testWidgets('can be reached at another address from now on', (tester) async {
      final ctx = await _open(tester, 'Server', answers);

      await ctx.choose('Server address');
      await ctx.enter('2');

      expect(ctx.serverAddress, 'http://server2');
      expect(ctx.server.to('/System/Endpoint').last.uri.host, 'server2');
      await ctx.finish();
    });
  });

  for (final (device, isHdr, window, answer) in const [
    ('a TV with HDR', true, null, findsOneWidget),
    ('a TV without HDR', false, null, findsNothing),
    ('a computer with HDR', true, Size(1280, 800), findsNothing),
  ]) {
    testWidgets('texts over HDR ${answer == findsNothing ? 'cannot' : 'can'} be made darker on $device', (
      tester,
    ) async {
      final ctx = TestContext(tester, {'GET /Users/Me': _newPerson()});
      ctx.platform.hdr = [if (isHdr) VideoRangeType.hdr10];
      await ctx.start(window: window);

      await ctx.openSettings('Subtitles');

      expect(find.text('Colour', skipOffstage: false), findsOneWidget);
      expect(find.text('Brightness in HDR', skipOffstage: false), answer);
      await ctx.finish();
    });
  }

  group('about', () {
    setUp(() {
      LicenseRegistry.reset();
      LicenseRegistry.addLicense(
        () => Stream.fromIterable([
          LicenseEntryWithLineBreaks(['zeta'], List.filled(60, 'You may use zeta.').join('\n\n')),
          const LicenseEntryWithLineBreaks(['Alpha', 'zeta'], 'You may use both.'),
        ]),
      );
    });
    tearDown(LicenseRegistry.reset);

    testWidgets('shows the licences of what is inside, to the end', (tester) async {
      final ctx = await _open(tester, 'About Everyfin', const {});
      await ctx.shoot('about');
      await ctx.choose('Licences');
      expect(tester.getTopLeft(find.text('Alpha')).dy, lessThan(tester.getTopLeft(find.text('zeta')).dy));

      await ctx.choose('zeta');
      expect(find.text('You may use both.'), findsNothing);
      await ctx.press([for (var i = 0; i < 12; i++) down]);
      expect(find.text('You may use both.'), findsOneWidget);
      await ctx.back();

      expect(ctx.isHighlighted('zeta'), isTrue);
      await ctx.finish();
    });

    testWidgets('says that this TV has no HDR', (tester) async {
      final ctx = await _open(tester, 'About Everyfin', const {});

      expect(find.textContaining("This TV doesn't show HDR"), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says of HDR on a computer what the playback information says', (tester) async {
      final ctx = TestContext(tester, {'GET /Users/Me': _newPerson()});
      await ctx.start(window: const Size(1280, 720));

      await ctx.openSettings('About Everyfin');

      const words = 'HDR is shown in normal brightness here';
      expect(find.textContaining(words), findsOneWidget);
      const shown = (range: VideoRangeType.sdr, isConverted: true);
      expect(describePlayback(const PlaybackState(), null, shown).single.$2, endsWith(words));
      await ctx.finish();
    });

    testWidgets('says which kinds of HDR this TV shows', (tester) async {
      final ctx = TestContext(tester, {'GET /Users/Me': _newPerson()});
      ctx.platform.hdr = const [VideoRangeType.hdr10, VideoRangeType.hlg];
      await ctx.start();

      await ctx.openSettings('About Everyfin');

      expect(find.textContaining('HDR on this TV: HDR10, HLG'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('says where the code is', (tester) async {
      final ctx = await _open(tester, 'About Everyfin', const {});

      expect(find.textContaining('github.com/zackpollard/everyfin'), findsOneWidget);
      await ctx.finish();
    });

    test('has the licences of what we add ourselves', () async {
      final own = await readOwnLicences(TizenPlatform.licences).toList();

      expect(own.expand((entry) => entry.packages), [
        'Atkinson Hyperlegible Next',
        'Figtree',
        'Material Icons',
        'JSON for Modern C++',
        'flutter-tizen',
      ]);
      expect(own.every((entry) => entry.paragraphs.length > 5), isTrue);
    });
  });
}
