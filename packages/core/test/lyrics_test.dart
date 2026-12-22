import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

const _second = Duration(seconds: 1);

Lyrics? _read(List<Map<String, Object?>> lines) => Lyrics.read(LyricDto({'Lyrics': lines}));

Map<String, Object?> _line(String text, {int? at, List<Map<String, Object?>> cues = const []}) => {
  'Text': text,
  'Start': ?(at == null ? null : (_second * at).inTicks),
  'Cues': cues,
};

Map<String, Object?> _cue({required int at, required int end}) => {
  'Position': 0,
  'EndPosition': end,
  'Start': (_second * at).inTicks,
};

void main() {
  test('finds the line being sung', () {
    final sut = _read([_line('one', at: 2), _line('two', at: 5), _line('three', at: 9)])!;

    expect(sut.isTimed, isTrue);
    for (final (seconds, index) in [(0, -1), (1, -1), (2, 0), (4, 0), (5, 1), (60, 2)]) {
      expect(sut.indexAt(_second * seconds), index, reason: '$seconds s');
    }
  });

  test('knows when the next line starts, so that nobody has to keep looking', () {
    final sut = _read([_line('one', at: 2), _line('two', at: 5)])!;

    expect(sut.changeAfter(Duration.zero), _second * 2);
    expect(sut.changeAfter(_second * 2), _second * 5);
    expect(sut.changeAfter(_second * 5), isNull);
  });

  test('follows words that are timed, whatever white space the server kept', () {
    final sut = _read([
      _line('  I sing ', at: 1, cues: [_cue(at: 1, end: 3), _cue(at: 3, end: 9)]),
      _line('after', at: 6),
    ])!;
    final verse = sut.verses.first;

    expect(verse.text, 'I sing');
    expect(
      [
        for (final at in [0, 1, 2, 3]) verse.sungAt(_second * at),
      ],
      [0, 1, 1, 6],
    );
    expect(sut.changeAfter(_second), _second * 3);
    expect(sut.changeAfter(_second * 3), _second * 6);
  });

  test('words without times are there to read, all at once', () {
    final sut = _read([_line('one'), _line('')])!;

    expect(sut.isTimed, isFalse);
    expect(sut.indexAt(_second * 60), -1);
    expect(sut.changeAfter(Duration.zero), isNull);
    expect(sut.verses.first.sungAt(Duration.zero), 3);
  });

  test('empty lyrics are no lyrics', () {
    expect(_read(const []), isNull);
    expect(_read([_line(' ', at: 0)]), isNull);
  });
}
