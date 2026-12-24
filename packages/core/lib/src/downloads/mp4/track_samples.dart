import 'dart:math';

import 'mp4_fragment.dart';

/// Everything of one track that is in a file, one after the other.
class TrackSamples {
  TrackSamples(this.track);

  final Mp4Track track;
  final runs = <SampleRun>[];

  bool get isEmpty => runs.isEmpty;

  /// When the first sample is decoded, in the units of the track.
  int get start => runs.isEmpty ? 0 : runs.first.start;

  /// When the last one is over.
  int get end => _end;
  int _end = 0;

  Duration get endsAt => Duration(microseconds: end * Duration.microsecondsPerSecond ~/ track.timescale);

  int unitsOf(Duration time) => time.inMicroseconds * track.timescale ~/ Duration.microsecondsPerSecond;

  /// Puts [run] behind the others. The last of them lasts until then.
  void add(SampleRun run) {
    if (runs.lastOrNull?.durations case final durations?) {
      durations.last = max(0, durations.last + run.start - _end);
    }
    runs.add(run);
    _end = run.end;
  }

  /// Those that begin at [from] or later, and at [to] at the latest.
  List<({int time, int size})> between(int from, int to) {
    final found = <({int time, int size})>[];
    for (final (index, run) in runs.indexed) {
      final next = index + 1 < runs.length ? runs[index + 1].start : _end;
      if (next <= from || run.start > to) {
        continue;
      }

      var time = run.start;
      for (var i = 0; i < run.length; i++) {
        if (time >= from && time <= to) {
          found.add((time: time, size: run.sizes[i]));
        }
        time += run.durations[i];
      }
    }
    return found;
  }
}
