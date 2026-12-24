import 'dart:math';

import '../../constants.dart';
import 'mp4_fragment.dart';
import 'track_samples.dart';

/// What to do with a piece.
enum PieceUse {
  /// It goes behind what there is.
  next,

  /// All of it is there already.
  known,

  /// Something may be missing before it, which only an earlier piece can tell.
  apart,
}

/// Finds out where the pieces belong that a server makes of a video, so that they become one again.
///
/// As long as it goes on, each piece begins where the last one ended. After a break it begins anew, and what it then says
/// of time is not quite true: the first pictures follow each other too fast, the sound sets in more than half a second
/// late, and with some files everything is a picture later than before. So a piece that is there already has to come
/// first, and its pictures are recognised by how many bytes each has.
///
/// Pictures that the server converts are others each time, and so are the places where it begins a group of them. Such a
/// group has to be there from its first picture on, so it takes the place of what is there from then on.
///
/// Where there is only sound, the server counts from 0 again each time, and only its list says when that is.
class PieceJoiner {
  PieceJoiner(List<Mp4Track> tracks) : tracks = [for (final track in tracks) TrackSamples(track)];

  final List<TrackSamples> tracks;

  /// How much later the times of the server are here, by the ID of the track, since it last began.
  final _shifts = <int, int>{};

  /// The tracks that went on here since then.
  final _joined = <int>{};

  /// Whether the pictures are not those from before the break.
  bool _isRemade = false;

  /// Where the pictures ended when the server last began anew, or the sound where there are none.
  int _endBefore = 0;

  /// Of the last piece that was looked at.
  int? _sequence;
  bool _isAtEnd = false;

  /// Whether the server has begun anew twice and came to an end where this does.
  bool get isOver => _isOver;
  bool _isOver = false;

  bool get isEmpty => tracks.every((samples) => samples.isEmpty);

  /// How far it goes, in the time of the video.
  Duration get endsAt => _lead.endsAt;

  /// The pictures, or the sound where there are none.
  TrackSamples get _lead => tracks.where((samples) => samples.track.isVideo).firstOrNull ?? tracks.first;

  TrackSamples _samplesOf(SampleRun run) => tracks.firstWhere((samples) => samples.track.id == run.trackId);

  void add(Iterable<SampleRun> runs) {
    for (final run in runs) {
      _samplesOf(run).add(run);
    }
  }

  /// What to do with [fragment], and what of it is new, by the times here. [startsAt] is when it begins by the list of the
  /// server. [isSought] is for the first ones after a break.
  ({PieceUse use, List<SampleRun> runs}) place(
    Mp4Fragment fragment, {
    required Duration startsAt,
    required bool isSought,
  }) {
    final isGoingOn = _sequence != null && fragment.sequence == _sequence! + 1;
    _sequence = fragment.sequence;
    if (isEmpty) {
      _shifts.addAll({for (final samples in tracks) samples.track.id: 0});
      _joined.addAll(_shifts.keys);
      return (use: PieceUse.next, runs: fragment.runs);
    }

    final lead = _lead;
    if (!isGoingOn) {
      _isOver = _isAtEnd && !fragment.runs.any(_isBeyond);
      _isAtEnd = false;
      _endBefore = lead.end;
      _shifts.clear();
      _joined.clear();
    }
    if (_isOver) {
      // Where there is no next piece, the server begins some seconds before the end, and calls that the next one.
      return _known;
    }

    if (!isGoingOn && !isSought) {
      return _apart;
    }

    final placed = <SampleRun>[];
    for (final run in fragment.runs) {
      final shift = _shifts[run.trackId] ?? _findShift(run, startsAt: startsAt);
      if (shift == null) {
        return _apart;
      }

      _shifts[run.trackId] = shift;
      placed.add(_fit(run, shift));
    }
    if (!_shifts.containsKey(lead.track.id)) {
      return _apart;
    }

    // Also with pictures that came in the place of others.
    _isAtEnd = placed.any((run) => run.trackId == lead.track.id && _isAbout(run.end, _endBefore, lead));
    // This may be a single bit of sound, which was in the piece behind it before the break.
    final fresh = [...placed.where((run) => !run.isEmpty)];
    if (fresh.isEmpty) {
      return _known;
    }

    return fresh.any(_isTorn) ? _apart : (use: PieceUse.next, runs: [...fresh.map(_join)]);
  }

  static const ({PieceUse use, List<SampleRun> runs}) _apart = (use: PieceUse.apart, runs: []);
  static const ({PieceUse use, List<SampleRun> runs}) _known = (use: PieceUse.known, runs: []);

  /// Null when nothing of [run] is here, or not enough to be sure.
  int? _findShift(SampleRun run, {required Duration startsAt}) {
    final samples = _samplesOf(run);
    if (samples.isEmpty) {
      return 0;
    }

    if (!_lead.track.isVideo) {
      return samples.unitsOf(startsAt) - run.start;
    }

    final isVideo = samples.track.isVideo;
    final overlap = samples.end - run.start;
    final known = isVideo ? _recognise(run, samples) : null;
    if (isVideo) {
      _isRemade = known == null;
    }
    return known ?? (overlap >= samples.unitsOf(isVideo ? pictureOverlap : soundOverlap) ? 0 : null);
  }

  /// What of [run] goes behind what is here already.
  SampleRun _fit(SampleRun run, int shift) {
    final rest = _cut(run, shift);
    final isVideo = _samplesOf(run).track.isVideo;
    if (!isVideo || !_isRemade || _joined.contains(run.trackId) || !(rest.isEmpty || _isTorn(rest))) {
      return rest;
    }

    return _findSeam(run.from(0, start: run.start + shift)) ?? rest;
  }

  /// The first group of pictures in [run] that can take the place of what is there from then on.
  SampleRun? _findSeam(SampleRun run) {
    final samples = _samplesOf(run);
    for (var i = 0; i < run.length; i++) {
      if (run.keys[i] == 1) {
        final group = run.from(i, start: run.timeOf(i));
        if (samples.canEndBefore(group)) {
          return group;
        }
      }
    }
    return null;
  }

  /// Compares how many bytes each picture has. Those that were converted anew do not have the same.
  int? _recognise(SampleRun run, TrackSamples samples) {
    final margin = samples.unitsOf(pictureOverlap);
    final known = samples.between(run.start - margin, run.end + margin);
    int? best;
    for (var from = 0; from < known.length; from++) {
      final count = min(run.length, known.length - from);
      final isEnough = count == run.length || count >= alikePictures;
      if (!isEnough || !_isAlike(run, known, from, count)) {
        continue;
      }

      // The first ones of a run are those whose times are wrong.
      final shift = known[from + count - 1].time - run.timeOf(count - 1);
      if (shift.abs() <= margin && shift.abs() < (best?.abs() ?? margin + 1)) {
        best = shift;
      }
    }
    return best;
  }

  static bool _isAlike(SampleRun run, List<KnownSample> known, int from, int count) {
    for (var i = 0; i < count; i++) {
      if (run.sizes[i] != known[from + i].size) {
        return false;
      }
    }
    return true;
  }

  /// [run] at its time here, without what is here already.
  SampleRun _cut(SampleRun run, int shift) {
    var time = run.start + shift;
    var first = 0;
    while (!_joined.contains(run.trackId) && first < run.length && _isKnown(run, first, time)) {
      time += run.durations[first++];
    }
    return run.from(first, start: time);
  }

  /// Whether the one at [index] in [run] is here already, which begins at [time] or about then.
  bool _isKnown(SampleRun run, int index, int time) {
    final samples = _samplesOf(run);
    final last = samples.lastStart;
    if (last == null) {
      return time + run.durations[index] ~/ 2 < samples.unitsOf(_lead.endsAt);
    }

    final step = index > 0 ? run.durations[index - 1] : samples.end - last;
    return time <= last + (_isRecognised(samples) ? samples.unitsOf(timeRounding) : step ~/ 2);
  }

  /// Whether the times of these are exact since the server began anew.
  bool _isRecognised(TrackSamples samples) => samples.track.isVideo && !_isRemade;

  /// Whether [run] begins after everything of its track.
  bool _isBeyond(SampleRun run) {
    final samples = _samplesOf(run);
    return !samples.isEmpty && (run.start >= samples.end || _isAbout(run.start, samples.end, samples));
  }

  /// Whether two times of a track are the same one but for less than a picture.
  static bool _isAbout(int time, int other, TrackSamples samples) =>
      (time - other).abs() <= samples.runs.last.durations.last ~/ 2;

  /// Whether pictures would be missing that others are made from.
  bool _isTorn(SampleRun run) => _samplesOf(run).track.isVideo && !_joined.contains(run.trackId) && run.keys.first == 0;

  /// The first of a track after a break begin where the last ones end, or where one of them does that is another by now.
  /// Pictures that were recognised are at their time already.
  SampleRun _join(SampleRun run) {
    final samples = _samplesOf(run);
    final isFirst = _joined.add(run.trackId);
    if (!isFirst || samples.isEmpty || _isRecognised(samples)) {
      return run;
    }

    final place = samples.findPlace(run);
    _shifts[run.trackId] = _shifts[run.trackId]! + place - run.start;
    return run.from(0, start: place);
  }
}
