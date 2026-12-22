import 'package:core/core.dart';
import 'package:test/test.dart';

DateTime _at(int hour, [int minute = 0]) => DateTime.utc(2026, 5, 1, hour, minute);

Programme _programme(String id, DateTime start, DateTime end) =>
    Programme(id: id, channelId: 'c1', name: id, start: start, end: end);

const _step = Duration(hours: 2);

/// `a 20:00-21:00`, with `-` for a gap and `?` for what was not loaded.
List<String> _describe(List<GuideCell> cells) => [
  for (final cell in cells)
    '${cell.programme?.id ?? (cell.isLoaded ? '-' : '?')} ${_clock(cell.start)}-${_clock(cell.end)}',
];

String _clock(DateTime time) => '${time.hour}:${'${time.minute}'.padLeft(2, '0')}';

void main() {
  group('fillWithCells', () {
    for (final (name, programmes, expected) in [
      ('cuts an empty guide into steps', const <Programme>[], ['- 16:00-18:00', '- 18:00-20:00']),
      (
        'fills the gaps between programmes',
        [_programme('a', _at(16, 30), _at(17)), _programme('b', _at(18, 15), _at(20))],
        ['- 16:00-16:30', 'a 16:30-17:00', '- 17:00-18:00', '- 18:00-18:15', 'b 18:15-20:00'],
      ),
      (
        'keeps the real times of programmes that run over an edge',
        [_programme('a', _at(15), _at(17)), _programme('b', _at(17), _at(22))],
        ['a 15:00-17:00', 'b 17:00-22:00'],
      ),
      (
        'cuts a programme short where the next one starts',
        [_programme('a', _at(16), _at(19)), _programme('b', _at(18), _at(20))],
        ['a 16:00-18:00', 'b 18:00-20:00'],
      ),
      (
        'shows one of two programmes that start together',
        [_programme('a', _at(16), _at(18)), _programme('b', _at(16), _at(20))],
        ['b 16:00-20:00'],
      ),
      (
        'puts programmes in order',
        [_programme('b', _at(18), _at(20)), _programme('a', _at(16), _at(18))],
        ['a 16:00-18:00', 'b 18:00-20:00'],
      ),
    ]) {
      test(name, () {
        final cells = fillWithCells(programmes, start: _at(16), end: _at(20), step: _step);

        expect(_describe(cells), expected);
      });
    }
  });

  group('joinCells', () {
    List<GuideCell> before(List<Programme> programmes) =>
        fillWithCells(programmes, start: _at(12), end: _at(16), step: _step);
    List<GuideCell> after(List<Programme> programmes) =>
        fillWithCells(programmes, start: _at(16), end: _at(20), step: _step);
    final across = _programme('a', _at(15), _at(17));

    test('shows a programme that runs across a border once', () {
      final cells = joinCells([
        before([across]),
        after([across, _programme('b', _at(17), _at(20))]),
      ]);

      expect(_describe(cells), ['- 12:00-14:00', '- 14:00-15:00', 'a 15:00-17:00', 'b 17:00-20:00']);
    });

    test('takes over where the later stretch cuts it short', () {
      final cells = joinCells([
        before([across]),
        after([across, _programme('b', _at(16, 30), _at(20))]),
      ]);

      expect(_describe(cells).skip(2), ['a 15:00-16:30', 'b 16:30-20:00']);
    });

    test('keeps a programme whole when what follows was not loaded', () {
      final cells = joinCells([
        before([across]),
        cutGap(_at(16), _at(20), _step, isLoaded: false),
      ]);

      expect(_describe(cells).skip(2), ['a 15:00-17:00', '? 17:00-18:00', '? 18:00-20:00']);
    });

    test('keeps a programme whole when what came before was not loaded', () {
      final cells = joinCells([
        cutGap(_at(12), _at(16), _step, isLoaded: false),
        after([_programme('a', _at(13), _at(17)), _programme('b', _at(17), _at(20))]),
      ]);

      expect(_describe(cells), ['? 12:00-13:00', 'a 13:00-17:00', 'b 17:00-20:00']);
    });
  });
}
