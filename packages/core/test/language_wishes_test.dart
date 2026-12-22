import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

/// Tracks written as "ger", "ger forced", "ger default external" and so on. Audio is numbered from 0, subtitles from 10.
MediaSourceInfo _version({List<String> audio = const [], List<String> subtitles = const [], int? sound, int? shown}) =>
    MediaSourceInfo.of(
      defaultAudioStreamIndex: sound,
      defaultSubtitleStreamIndex: shown,
      mediaStreams: [
        for (final (index, words) in audio.indexed) _track(MediaStreamType.audio, index, words),
        for (final (index, words) in subtitles.indexed) _track(MediaStreamType.subtitle, 10 + index, words),
      ],
    );

MediaStream _track(MediaStreamType type, int index, String words) => MediaStream.of(
  type: type,
  index: index,
  language: words.split(' ').first,
  title: words.contains('commentary') ? 'Commentary' : null,
  isDefault: words.contains('default'),
  isForced: words.contains('forced'),
  isExternal: words.contains('external'),
);

void main() {
  group('listWishes', () {
    for (final (name, first, others, wishes) in [
      ('has the first one before the others', 'ger', ['eng', null, 'fre'], ['de', 'en', 'fr']),
      ('has each language once, however it is written', 'deu', ['ger', 'eng'], ['de', 'en']),
      ('is empty without a preference', null, ['eng'], <String>[]),
      ('is empty where that is written as nothing', '', ['eng'], <String>[]),
      ('is empty for the language a film was made in', 'OriginalLanguage', ['eng'], <String>[]),
    ]) {
      test(name, () => expect(listWishes(first, others: others), wishes));
    }
  });

  group('findWishedSound', () {
    for (final (name, audio, found) in [
      ('leaves it to the server where the first is there', ['jpn', 'eng', 'ger'], null),
      ('takes the second where the first is missing', ['jpn', 'fre', 'eng'], 2),
      ('goes on to the third', ['jpn', 'fre'], 1),
      ('takes the track the file starts with', ['eng', 'eng default'], 1),
      ('prefers the film in another language to somebody talking over it', ['jpn', 'eng commentary', 'fre'], 2),
      ('takes that all the same where nothing else is left', ['jpn', 'eng commentary'], 1),
      ('leaves it to the server where all are missing', ['jpn', 'ita'], null),
    ]) {
      test(name, () => expect(findWishedSound(_version(audio: audio), wishes: ['de', 'en', 'fr']), found));
    }

    test('knows nothing better without a wish', () {
      expect(findWishedSound(_version(audio: ['jpn', 'eng']), wishes: const []), isNull);
    });
  });

  group('findWishedSubtitles', () {
    int? find(
      SubtitleChoice mode,
      List<String> subtitles, {
      String heard = 'jpn',
      int? shown,
      List<String> wishes = const ['de', 'en', 'fr'],
    }) => findWishedSubtitles(
      _version(audio: [heard], subtitles: subtitles, sound: 0, shown: shown),
      wishes: wishes,
      mode: mode,
      heard: 0,
    );

    for (final (name, mode, heard, subtitles, found) in [
      ('always: the next language', SubtitleChoice.always, 'jpn', ['ita', 'fre', 'eng'], 12),
      ('always: whole ones before forced ones', SubtitleChoice.always, 'jpn', ['eng forced', 'fre'], 11),
      ('always: forced ones where there is nothing else', SubtitleChoice.always, 'jpn', ['ita', 'fre forced'], 11),
      ('always: files beside the video first', SubtitleChoice.always, 'jpn', ['eng default', 'eng external'], 11),
      ('always: none in a language nobody asked for', SubtitleChoice.always, 'jpn', ['ita'], noSubtitles),
      ('smart: the next language', SubtitleChoice.smart, 'jpn', ['fre', 'eng'], 11),
      ('smart: none in the language that is heard', SubtitleChoice.smart, 'eng', ['eng'], noSubtitles),
      ('smart: none in one that is wanted less than that', SubtitleChoice.smart, 'eng', ['fre'], noSubtitles),
      ('smart: one that is wanted more than that', SubtitleChoice.smart, 'fre', ['eng'], 10),
      ('smart: signs for someone who understands the rest', SubtitleChoice.smart, 'ger', ['eng', 'eng forced'], 11),
      ('smart: signs that do not name their language', SubtitleChoice.smart, 'eng', ['und', 'und forced'], 11),
      ('smart: no signs in a film nobody understands', SubtitleChoice.smart, 'jpn', ['ita forced'], noSubtitles),
      ('forced: only those', SubtitleChoice.onlyForced, 'jpn', ['eng', 'fre forced'], 11),
      (
        'forced: a language that was asked for first',
        SubtitleChoice.onlyForced,
        'jpn',
        ['und forced', 'eng forced'],
        11,
      ),
      ('as the file says: what is marked', SubtitleChoice.standard, 'jpn', ['eng', 'fre default', 'eng default'], 12),
      ('as the file says: files first', SubtitleChoice.standard, 'jpn', ['eng default', 'fre external'], 11),
      ('as the file says: forced ones too', SubtitleChoice.standard, 'jpn', ['eng', 'eng forced'], 11),
      ('as the file says: nothing without a mark', SubtitleChoice.standard, 'jpn', ['eng', 'fre'], null),
      (
        'as the file says: left alone in another language',
        SubtitleChoice.standard,
        'jpn',
        ['ita default', 'eng'],
        null,
      ),
      ('never', SubtitleChoice.none, 'jpn', ['eng default'], noSubtitles),
    ]) {
      test(name, () => expect(find(mode, subtitles, heard: heard), found));
    }

    test('leaves the choice of the server alone in the first language', () {
      expect(find(SubtitleChoice.always, ['ger', 'ger'], shown: 11), isNull);
    });

    test('leaves everything to the server without a wish', () {
      expect(find(SubtitleChoice.always, ['eng'], wishes: const []), isNull);
    });

    test('goes by what is heard instead of what the server expected', () {
      final version = _version(audio: ['jpn', 'eng'], subtitles: ['eng'], sound: 0, shown: 10);
      int? find(int heard) => findWishedSubtitles(version, wishes: ['en'], mode: SubtitleChoice.smart, heard: heard);

      expect((find(0), find(1)), (null, noSubtitles));
    });
  });
}
