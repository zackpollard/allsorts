import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

MediaStream _audio(int index, {String? language, String codec = 'aac', String? title}) =>
    MediaStream.of(type: MediaStreamType.audio, index: index, language: language, codec: codec, displayTitle: title);

MediaStream _subtitle(int index, {String? language, String codec = 'subrip', String? title}) =>
    MediaStream.of(type: MediaStreamType.subtitle, index: index, language: language, codec: codec, displayTitle: title);

MediaSourceInfo _source(List<MediaStream> streams, {String name = 'HD'}) =>
    MediaSourceInfo.of(id: 'next', name: name, mediaStreams: streams);

void main() {
  final audio = [_audio(1, language: 'eng'), _audio(2, language: 'dan', codec: 'ac3')];
  final subtitles = [_subtitle(3, language: 'eng'), _subtitle(4, language: 'dan')];

  group('carryTracks', () {
    test('finds the same tracks where the next file has them elsewhere', () {
      final previous = PlaybackState(source: _source([...audio, ...subtitles]), audioIndex: 2, subtitleIndex: 4);
      final next = _source([
        _subtitle(0, language: 'dan'),
        _subtitle(1, language: 'eng'),
        _audio(2, language: 'dan', codec: 'ac3'),
        _audio(3, language: 'eng'),
      ]);

      final tracks = carryTracks(previous: previous, next: next);

      expect((tracks.sourceId, tracks.audioIndex, tracks.subtitleIndex), ('next', 2, 0));
    });

    test('finds the language in another place and another format', () {
      final previous = PlaybackState(source: _source([...audio, ...subtitles]), audioIndex: 2, subtitleIndex: 4);
      final next = _source([
        _audio(1, language: 'da', codec: 'eac3'),
        _audio(2, language: 'eng', codec: 'ac3'),
        _subtitle(3, language: 'dan', codec: 'ass'),
        _subtitle(4, language: 'eng'),
      ]);

      final tracks = carryTracks(previous: previous, next: next);

      expect((tracks.audioIndex, tracks.subtitleIndex), (1, 3));
    });

    test('leaves it to the server when nothing in the next file is like it', () {
      final previous = PlaybackState(source: _source([...audio, ...subtitles]), audioIndex: 2, subtitleIndex: 4);
      final next = _source([
        _audio(1, language: 'jpn', codec: 'flac'),
        _audio(2, language: 'eng', codec: 'aac'),
        _subtitle(3, language: 'eng'),
      ]);

      final tracks = carryTracks(previous: previous, next: next);

      expect((tracks.audioIndex, tracks.subtitleIndex), (null, null));
    });

    test('keeps two subtitles together', () {
      final source = _source([...audio, ...subtitles]);
      final previous = PlaybackState(source: source, audioIndex: 1, subtitleIndex: 3, secondSubtitleIndex: 4);

      final tracks = carryTracks(previous: previous, next: source);

      expect((tracks.subtitleIndex, tracks.secondSubtitleIndex), (3, 4));
    });

    test('keeps subtitles off, unless there were none to choose from', () {
      final next = _source([...audio, ...subtitles]);

      final off = carryTracks(
        previous: PlaybackState(source: next, audioIndex: 1),
        next: next,
      );
      final none = carryTracks(
        previous: PlaybackState(source: _source(audio), audioIndex: 1),
        next: next,
      );

      expect(off.subtitleIndex, noSubtitles);
      expect(none.subtitleIndex, isNull);
    });

    test('carries only what the settings allow', () {
      final source = _source([...audio, ...subtitles]);
      final previous = PlaybackState(source: source, audioIndex: 2, subtitleIndex: 4);

      final tracks = carryTracks(previous: previous, next: source, isAudioKept: false, areSubtitlesKept: false);

      expect((tracks.audioIndex, tracks.subtitleIndex), (null, null));
    });
  });

  test('sortTracks puts the languages of someone first, and leaves out none', () {
    final tracks = [
      _subtitle(1, language: 'ara'),
      _subtitle(2),
      _subtitle(3, language: 'deu'),
      _subtitle(4, language: 'eng'),
      _subtitle(5, language: 'ger'),
    ];

    expect(sortTracks(tracks, languages: ['ger', 'en', null, 'und']).map((track) => track.index), [3, 4, 5, 1, 2]);
  });

  group('findRenumbered', () {
    MediaStream beside(int index, String path) =>
        MediaStream.of(type: MediaStreamType.subtitle, index: index, isExternal: true, path: path);
    final before = _source([beside(0, 'a.srt'), beside(1, 'b.srt'), _audio(2), _subtitle(3), _subtitle(4)]);

    for (final (what, after, index, found) in [
      ('a track in the file', _source([beside(0, 'b.srt'), _audio(1), _subtitle(2), _subtitle(3)]), 4, 3),
      ('a file beside it', _source([beside(0, 'b.srt'), _audio(1), _subtitle(2), _subtitle(3)]), 1, 0),
      ('a file that is gone', _source([beside(0, 'b.srt'), _audio(1), _subtitle(2), _subtitle(3)]), 0, null),
      ('nothing', _source([_audio(0)]), null, null),
    ]) {
      test('finds $what', () => expect(findRenumbered(index, before: before, after: after), found));
    }
  });

  group('findSameVersion', () {
    final next = BaseItemDto.of(
      mediaSources: [
        _source(audio, name: '4K'),
        _source(audio),
      ],
    );

    test('goes by name', () => expect(findSameVersion(_source(audio), next)?.name, 'HD'));

    test('finds nothing under another name', () => expect(findSameVersion(_source(audio, name: 'x'), next), isNull));

    test('has nothing to say about an item with one version', () {
      expect(findSameVersion(_source(audio), BaseItemDto.of(mediaSources: [_source(audio)])), isNull);
    });
  });
}
