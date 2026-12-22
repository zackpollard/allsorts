import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

Map<String, Object?> _newTrack(int index, String language, {String type = 'Subtitle', String codec = 'subrip'}) => {
  'Type': type,
  'Index': index,
  'Codec': codec,
  'Language': language,
  'DisplayTitle': language.toUpperCase(),
  if (type == 'Subtitle') 'IsTextSubtitleStream': codec == 'subrip',
};

/// Subtitles in many languages. The English ones are far down, and the last are pictures.
final _film = newFilm(
  1,
  extra: {
    'MediaSources': [
      {
        'Id': 'm1',
        'Container': 'mkv',
        'SupportsDirectPlay': true,
        'DefaultAudioStreamIndex': 1,
        'MediaStreams': [
          {'Type': 'Video', 'Index': 0, 'Codec': 'h264'},
          _newTrack(1, 'eng', type: 'Audio', codec: 'dts'),
          _newTrack(2, 'dan', type: 'Audio', codec: 'aac'),
          _newTrack(3, 'ara'),
          _newTrack(4, 'chi'),
          _newTrack(5, 'dan'),
          _newTrack(6, 'eng'),
          _newTrack(7, 'fre', codec: 'dvdsub'),
        ],
      },
    ],
  },
);

final _answers = {
  'GET /Users/Me': {
    'Id': 'u1',
    'Name': 'Zed',
    'Policy': {'EnableVideoPlaybackTranscoding': true},
    'Configuration': {'SubtitleLanguagePreference': 'dan'},
  },
  'POST /Items/m1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': _film['MediaSources']},
};

void main() {
  testWidgets('own languages come first, none is left out, and what has to be converted says so', (tester) async {
    final ctx = await TestContext.onPageOf(tester, _film, _answers);
    await ctx.press([down, select]);
    expect(ctx.choices, ['ENG', 'DAN']);
    expect(find.text('Converted by your server'), findsOneWidget);
    await ctx.shoot('tracks_audio');

    await ctx.back();
    await ctx.press([right, select]);

    expect(ctx.choices, ['Off', 'DAN', 'ENG', 'ARA', 'CHI', 'FRE']);
    expect(find.text('Picture converted by your server'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the further languages of someone count as their own, and are used where the first is missing', (
    tester,
  ) async {
    final ctx = await TestContext.onPageOf(
      tester,
      _film,
      {
        ..._answers,
        'GET /Users/Me': {
          ...?_answers['GET /Users/Me'],
          'Configuration': {
            'AudioLanguagePreference': 'ger',
            'SubtitleLanguagePreference': 'ger',
            'SubtitleMode': 'Always',
          },
        },
      },
      (person) {
        person.otherAudioLanguages.first.value = 'dan';
        person.otherSubtitleLanguages.first.value = 'chi';
      },
    );
    expect(find.text('Audio: DAN'), findsOneWidget);
    expect(find.text('Subtitles: CHI'), findsOneWidget);
    await ctx.press([down, right, select]);
    expect(ctx.choices, ['Off', 'CHI', 'DAN', 'ENG', 'ARA', 'FRE']);
    await ctx.back();

    await ctx.press([up, select]);

    final asked = ctx.server.to('/Items/m1/PlaybackInfo').last.body! as Map<String, Object?>;
    expect((asked['AudioStreamIndex'], asked['SubtitleStreamIndex']), (2, 4));
    await ctx.finish();
  });

  testWidgets('the language that is on comes first as well', (tester) async {
    final ctx = await TestContext.onPageOf(tester, _film, _answers);
    await ctx.press([down, right, select]);
    await ctx.choose('CHI');

    await ctx.press([select]);

    expect(ctx.choices, ['Off', 'CHI', 'DAN', 'ENG', 'ARA', 'FRE']);
    expect(ctx.isHighlighted('CHI'), isTrue);
    await ctx.finish();
  });
}
