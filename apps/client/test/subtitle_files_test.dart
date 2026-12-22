import 'dart:async';

import 'package:client/components/option_menu.dart';
import 'package:client/screens/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _file = <String, Object?>{
  'Type': 'Subtitle',
  'Index': 0,
  'Codec': 'subrip',
  'DisplayTitle': 'Danish - SUBRIP - External',
  'IsExternal': true,
  'IsTextSubtitleStream': true,
  'Path': '/films/one.da.srt',
};

/// Film 1 with these tracks besides its own.
Map<String, Object?> _newFilm([List<Map<String, Object?>> files = const []]) {
  final film = newFilm(1);
  final source = (film['MediaSources']! as List<Object?>).single! as Map<String, Object?>;
  return {
    ...film,
    'MediaSources': [
      {
        ...source,
        'MediaStreams': [...files, ...source['MediaStreams']! as List<Object?>],
      },
    ],
  };
}

Map<String, Object?> _newMe({bool isAdministrator = false, bool canManageSubtitles = false}) => {
  'Id': 'u1',
  'Policy': {
    'EnableMediaPlayback': true,
    'IsAdministrator': isAdministrator,
    'EnableSubtitleManagement': canManageSubtitles,
  },
};

/// Holds select on the film in the row of new things.
Future<TestContext> _openMenu(
  WidgetTester tester,
  Map<String, Object?> film,
  Map<String, Object?> me, [
  Map<String, Object?> answers = const {},
]) async {
  final ctx = TestContext(tester, {
    'GET /Items/Latest': [film],
    'GET /Items/m1': film,
    'GET /Users/Me': me,
    'GET /Localization/Cultures': [
      {'DisplayName': 'Danish', 'TwoLetterISOLanguageName': 'da', 'ThreeLetterISOLanguageName': 'dan'},
      {'DisplayName': 'English', 'TwoLetterISOLanguageName': 'en', 'ThreeLetterISOLanguageName': 'eng'},
    ],
    ...answers,
  });
  await ctx.start();
  await ctx.press([down]);
  await ctx.hold(select);
  return ctx;
}

void main() {
  for (final (name, me, isSearchOffered, isDeletingOffered) in [
    ('someone who may only watch gets neither', _newMe(), false, false),
    ('someone who may manage subtitles can search', _newMe(canManageSubtitles: true), true, false),
    ('an administrator can also delete', _newMe(isAdministrator: true), true, true),
  ]) {
    testWidgets(name, (tester) async {
      final ctx = await _openMenu(tester, _newFilm([_file]), me);

      expect(ctx.choices.contains('Search for subtitles'), isSearchOffered);
      expect(ctx.choices.contains('Delete subtitles'), isDeletingOffered);
      await ctx.finish();
    });
  }

  testWidgets('there is nothing to delete without files', (tester) async {
    final ctx = await _openMenu(tester, _newFilm(), _newMe(isAdministrator: true));

    expect(ctx.choices, isNot(contains('Delete subtitles')));
    await ctx.finish();
  });

  group('searching', () {
    const results = {
      'GET /Items/source1/RemoteSearch/Subtitles/dan': [
        {'Id': 'r1', 'Name': 'Film.1.2001', 'ProviderName': 'Subs', 'Format': 'srt'},
      ],
    };

    testWidgets('adds what someone chooses, without playing the film', (tester) async {
      final ctx = await _openMenu(tester, _newFilm(), _newMe(canManageSubtitles: true), results);
      await ctx.choose('Search for subtitles');
      await ctx.choose('Danish');
      final fetched = Completer<Object?>();
      ctx.server.answers['POST /Items/source1/RemoteSearch/Subtitles/r1'] = fetched;

      await ctx.press([select]);
      expect(find.text('Your server is fetching the subtitles'), findsOneWidget);
      ctx.server.answers['GET /Items/m1'] = _newFilm([_file]);
      fetched.complete(204);
      await ctx.settle(const Duration(seconds: 3));

      expect(find.text('The subtitles were added'), findsOneWidget);
      expect(ctx.server.changes, ['POST /Items/source1/RemoteSearch/Subtitles/r1']);
      expect(find.byType(PlayerScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('says what kind of subtitles each result has', (tester) async {
      final ctx = await _openMenu(tester, _newFilm(), _newMe(canManageSubtitles: true), {
        'GET /Items/source1/RemoteSearch/Subtitles/dan': [
          {
            'Id': 'r1',
            'Name': 'plain',
            'IsHashMatch': false,
            'Forced': false,
            'HearingImpaired': false,
            'Format': 'srt',
          },
          {'Id': 'r2', 'Name': 'signs', 'Forced': true, 'MachineTranslated': true},
          {'Id': 'r3', 'Name': 'sounds', 'IsHashMatch': true, 'HearingImpaired': true},
          // Some call one translation both.
          {'Id': 'r4', 'Name': 'robot', 'AiTranslated': true, 'MachineTranslated': true},
        ],
      });
      await ctx.choose('Search for subtitles');
      await ctx.choose('Danish');

      expect(
        [for (final row in tester.widgetList<OptionRow>(find.byType(OptionRow))) (row.option.label, row.option.detail)],
        [
          ('sounds', 'Made for this file  ·  For the hard of hearing'),
          ('plain', 'SRT'),
          ('signs', 'Translated by a machine  ·  Forced'),
          ('robot', 'Translated by AI'),
        ],
      );
      await ctx.finish();
    });

    testWidgets('says so when the server refuses', (tester) async {
      final ctx = await _openMenu(tester, _newFilm(), _newMe(canManageSubtitles: true), {
        ...results,
        'POST /Items/source1/RemoteSearch/Subtitles/r1': 500,
      });
      await ctx.choose('Search for subtitles');
      await ctx.choose('Danish');

      await ctx.press([select]);

      expect(find.text("Your server couldn't fetch these subtitles"), findsOneWidget);
      await ctx.finish();
    });
  });

  group('deleting', () {
    testWidgets('asks first, and starts on keeping them', (tester) async {
      final ctx = await _openMenu(tester, _newFilm([_file]), _newMe(isAdministrator: true));

      await ctx.choose('Delete subtitles');
      expect(find.text('one.da.srt'), findsOneWidget);
      await ctx.press([select]);
      expect(find.text('Delete Danish - SUBRIP - External?'), findsOneWidget);
      await ctx.press([select]);

      expect(ctx.server.changes, isEmpty);
      await ctx.finish();
    });

    testWidgets('has the server delete the file of this version', (tester) async {
      final ctx = await _openMenu(tester, _newFilm([_file]), _newMe(isAdministrator: true), {
        'DELETE /Videos/source1/Subtitles/0': 204,
      });

      await ctx.choose('Delete subtitles');
      await ctx.press([select]);
      await ctx.press([right, select]);

      expect(ctx.server.changes, ['DELETE /Videos/source1/Subtitles/0']);
      expect(find.text('Danish - SUBRIP - External was deleted'), findsOneWidget);
      await ctx.finish();
    });
  });
}
