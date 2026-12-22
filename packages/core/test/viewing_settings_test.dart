import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

void main() {
  group('ViewingSettings', () {
    Future<Profile> load(Map<String, Object?> custom) async {
      final server = FakeServer({
        'GET /Users/Me': {
          'Id': 'u1',
          'Configuration': <String, Object?>{'AudioLanguagePreference': 'dan'},
        },
        'GET /DisplayPreferences/usersettings': {'CustomPrefs': custom},
      });
      final profile = Profile(client: server.client(), logger: MemoryLogger());
      await profile.load();
      return profile;
    }

    test('reads the lengths other apps have written', () async {
      final profile = await load({'skipForwardLength': '15000', 'skipBackLength': 'nonsense'});

      expect(profile.skipForwardLength, const Duration(seconds: 15));
      expect(profile.skipBackLength, defaultSkipBack);
    });

    test('knows the languages', () async {
      final profile = await load({});

      expect(profile.audioLanguage.value, 'dan');
      expect(profile.subtitleLanguage.value, isNull);
    });
  });

  test('SubtitleChoice takes a name it does not know for the usual one', () {
    expect(SubtitleChoice.of('OnlyForced'), SubtitleChoice.onlyForced);
    expect(SubtitleChoice.of('New'), SubtitleChoice.standard);
  });

  test('Languages asks once, but again after a failure', () async {
    final server = FakeServer({'GET /Localization/Cultures': const ServerUnreachable('')});
    final sut = Languages(server.client());
    await expectLater(sut.getAll(), throwsA(isA<ServerUnreachable>()));
    server.answers['GET /Localization/Cultures'] = [
      {'DisplayName': 'English', 'ThreeLetterISOLanguageName': 'eng'},
      {'DisplayName': 'Danish', 'ThreeLetterISOLanguageName': 'dan'},
      {'DisplayName': 'Nothing', 'ThreeLetterISOLanguageName': ''},
    ];

    await sut.getAll();
    final all = await sut.getAll();

    expect(all.map((language) => language.displayName), ['Danish', 'English']);
    expect(server.requests, hasLength(2));
  });

  test('Languages puts the likely ones first, by either of their codes', () async {
    final server = FakeServer({
      'GET /Localization/Cultures': [
        for (final (name, two, three) in [
          ('French', 'fr', 'fre'),
          ('Danish', 'da', 'dan'),
          ('Acoli', '', 'ach'),
          ('English', 'en', 'eng'),
        ])
          {'DisplayName': name, 'TwoLetterISOLanguageName': two, 'ThreeLetterISOLanguageName': three},
      ],
    });

    final all = await Languages(server.client()).getAll(likely: {'fre', '', null, 'en'});

    expect(all.map((language) => language.displayName), ['English', 'French', 'Acoli', 'Danish']);
  });
}
