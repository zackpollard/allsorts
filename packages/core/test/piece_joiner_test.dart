import 'dart:typed_data';

import 'package:core/src/downloads/mp4/mp4_boxes.dart';
import 'package:core/src/downloads/mp4/mp4_fragment.dart';
import 'package:core/src/downloads/mp4/piece_joiner.dart';
import 'package:test/test.dart';

/// In milliseconds. The pictures of old recordings and of phones do not come at an even pace.
const _short = 16;
const _long = 50;

void main() {
  late PieceJoiner sut;

  setUp(() {
    final track = Mp4Track(
      box: readBoxes(writeBox('trak', (_) {})).single,
      id: 1,
      timescale: 1000,
      isVideo: true,
      delay: 0,
      defaults: (duration: 0, size: 0, flags: 0),
    );
    sut = PieceJoiner([track]);
  });

  /// Pictures that begin at [times], the last of which is said to be this long. So many of them make a [group].
  SampleRun runOf(List<int> times, {required int last, int seed = 0, int group = 20}) => SampleRun(
    trackId: 1,
    start: times.first,
    offset: 0,
    sizes: Uint32List.fromList([for (final time in times) 1000 + time + seed]),
    durations: Uint32List.fromList([for (var i = 1; i < times.length; i++) times[i] - times[i - 1], last]),
    shifts: Int32List(times.length),
    keys: Uint8List.fromList([for (var i = 0; i < times.length; i++) i % group == 0 ? 1 : 0]),
  );

  PieceUse put(SampleRun run, {int sequence = 1, bool isSought = false}) {
    final (:use, :runs) = sut.place(
      Mp4Fragment(sequence: sequence, runs: [run]),
      startsAt: Duration.zero,
      isSought: isSought,
    );
    sut.add(runs);
    return use;
  }

  List<int> readTimes() => [
    for (final run in sut.tracks.single.runs)
      for (var i = 0; i < run.length; i++) run.timeOf(i),
  ];

  List<int> count(int from, int length, int number) => [for (var i = 0; i < number; i++) from + i * length];

  for (final (name, before, after) in [('faster', _long, _short), ('slower', _short, _long)]) {
    group('where a film becomes $name', () {
      final first = count(0, before, 40);
      final second = count(first.last + before, after, 40);

      test('every picture stays', () {
        put(runOf(first, last: before));
        put(runOf(second, last: after), sequence: 2);
        expect(readTimes(), [...first, ...second]);
        expect(sut.endsAt, Duration(milliseconds: second.last + after));
      });

      // How long the last one of a piece takes is only a guess.
      test('every picture stays after a break', () {
        final all = [...first, ...count(first.last + after, after, 40)];
        put(runOf(first, last: before));
        expect(put(runOf(all.sublist(20, 60), last: after), isSought: true), PieceUse.next);
        expect(put(runOf(all.sublist(60), last: after), sequence: 2), PieceUse.next);
        expect(readTimes(), all);
      });

      test('pictures that are converted anew take the place of the right ones after a break', () {
        final all = [...first, ...count(second.first, after, 100)];
        put(runOf(all.take(120).toList(), last: after));
        // A bit off, as they are when the server counts in other units.
        final again = [for (final time in all.skip(40)) time + 1];
        expect(put(runOf(again, last: after, seed: 7, group: 100), isSought: true), PieceUse.next);
        expect(readTimes(), all);
        expect([for (final run in sut.tracks.single.runs) run.length], [40, 100]);
      });
    });
  }
}
