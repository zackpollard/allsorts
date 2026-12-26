import 'dart:math';

import '../../constants.dart';
import 'mp4_fragment.dart';

/// When a sample is decoded, how much later it is shown, and how many bytes it has.
typedef KnownSample = ({int time, int shift, int size});

/// Everything of one track that is in a file, one after the other.
class TrackSamples {
  TrackSamples(this.track);

  final Mp4Track track;
  final runs = <SampleRun>[];

  bool get isEmpty => runs.isEmpty;

  /// How many bytes all of them have.
  int get size => runs.expand((run) => run.sizes).fold(0, (sum, size) => sum + size);

  /// When the first sample is decoded, in the units of the track.
  int get start => runs.isEmpty ? 0 : runs.first.start;

  /// When the last one is over.
  int get end => _end;
  int _end = 0;

  Duration get endsAt => Duration(microseconds: end * Duration.microsecondsPerSecond ~/ track.timescale);

  int unitsOf(Duration time) => time.inMicroseconds * track.timescale ~/ Duration.microsecondsPerSecond;

  /// When the last one is decoded. Unlike the end of it that is no guess of the server.
  int? get lastStart => _lastStart;
  int? _lastStart;

  /// Puts [run] behind the others, and in the place of those that are there from then on. The last of them lasts until then.
  void add(SampleRun run) {
    _endBefore(run.start);
    if (runs.lastOrNull?.durations case final durations?) {
      durations.last += run.start - _end;
    }
    runs.add(run);
    _end = run.end;
    _lastStart = _end - run.durations.last;
  }

  /// Leaves out what begins at [time] or later.
  void _endBefore(int time) {
    while (runs.isNotEmpty && runs.last.timeOf(runs.last.length - 1) >= time) {
      final last = runs.removeLast();
      final count = [for (var i = 0; i < last.length; i++) last.timeOf(i)].where((begin) => begin < time).length;
      if (count > 0) {
        runs.add(last.until(count));
      }
      _end = runs.lastOrNull?.end ?? 0;
    }
  }

  /// Whether [run] can take the place of all that is there from then on: no picture stays that is made from one that goes.
  bool canEndBefore(SampleRun run) {
    final start = findPlace(run);
    final shownFrom =
        start - run.start + [for (var i = 0; i < run.length; i++) run.timeOf(i) + run.shifts[i]].reduce(min);
    return between(start - unitsOf(pictureOverlap), _end).every((sample) {
      final isGone = sample.time >= start;
      final isShownLater = sample.time + sample.shift >= shownFrom - unitsOf(timeRounding);
      return isGone == isShownLater;
    });
  }

  /// When [run] begins that goes behind these, or in the place of some: when one of them does, or where they end. The times
  /// of the server are off by half a picture at the most.
  int findPlace(SampleRun run) {
    final half = (run.durations.first + 1) ~/ 2;
    int measure(int time) => (time - run.start).abs();
    final places = [_end, for (final sample in between(run.start - half, run.start + half)) sample.time]
      ..sort((a, b) => measure(a).compareTo(measure(b)));
    return measure(places.first) <= half ? places.first : run.start;
  }

  /// Those that begin at [from] or later, and at [to] at the latest.
  List<KnownSample> between(int from, int to) {
    final found = <KnownSample>[];
    for (final (index, run) in runs.indexed) {
      final next = index + 1 < runs.length ? runs[index + 1].start : _end;
      if (next <= from || run.start > to) {
        continue;
      }

      var time = run.start;
      for (var i = 0; i < run.length; i++) {
        if (time >= from && time <= to) {
          found.add((time: time, shift: run.shifts[i], size: run.sizes[i]));
        }
        time += run.durations[i];
      }
    }
    return found;
  }
}
