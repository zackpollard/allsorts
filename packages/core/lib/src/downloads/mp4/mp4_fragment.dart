import 'dart:typed_data';

import 'mp4_boxes.dart';

/// What the head of a video in pieces says about one of its tracks.
class Mp4Track {
  Mp4Track({
    required this.box,
    required this.id,
    required this.timescale,
    required this.isVideo,
    required this.delay,
    required this.defaults,
  });

  /// As the server described it.
  final Mp4Box box;
  final int id;

  /// How many of its units make a second.
  final int timescale;
  final bool isVideo;

  /// By how much everything is shown earlier than the times say that are written down.
  final int delay;
  final SampleDefaults defaults;
}

/// For samples about which a piece says nothing of its own.
typedef SampleDefaults = ({int duration, int size, int flags});

/// Throws [FormatException].
List<Mp4Track> readTracks(Mp4Box moov) {
  final defaults = {
    for (final box in moov.findAll(['mvex', 'trex'])) ..._readDefaults(BoxReader(box)),
  };
  return [
    for (final box in moov.findAll(['trak'])) _readTrack(box, defaults),
  ];
}

Map<int, SampleDefaults> _readDefaults(BoxReader reader) {
  final id = reader.next();
  reader.skip(4);
  return {id: (duration: reader.next(), size: reader.next(), flags: reader.next())};
}

/// How many units make a second, in the header of a file or of what a track holds.
int readTimescale(Mp4Box header) =>
    (BoxReader(header)
          ..nextTime()
          ..nextTime())
        .next();

Mp4Track _readTrack(Mp4Box box, Map<int, SampleDefaults> defaults) {
  final header = BoxReader(box.find(['tkhd']))
    ..nextTime()
    ..nextTime();
  final handler = BoxReader(box.find(['mdia', 'hdlr']))..skip(4);
  final id = header.next();
  return Mp4Track(
    box: box,
    id: id,
    timescale: readTimescale(box.find(['mdia', 'mdhd'])),
    isVideo: handler.next() == _video,
    delay: switch (box.findAll(['edts', 'elst']).firstOrNull) {
      final Mp4Box list => _readDelay(BoxReader(list)),
      null => 0,
    },
    defaults: defaults[id] ?? (throw FormatException('Nothing about the pieces of track $id')),
  );
}

/// The letters `vide`.
const _video = 0x76696465;

/// Entries without a place only say that nothing is shown at first, which the times of the samples say themselves.
int _readDelay(BoxReader list) {
  for (var left = list.next(); left > 0; left--) {
    list.nextTime();
    final place = list.version == 0 ? list.nextSigned() : list.nextLong();
    if (place >= 0) {
      return place;
    }

    list.skip(4);
  }
  return 0;
}

/// Samples of one track that follow each other: pictures, or bits of sound.
class SampleRun {
  SampleRun({
    required this.trackId,
    required this.start,
    required this.offset,
    required this.sizes,
    required this.durations,
    required this.shifts,
    required this.keys,
  });

  final int trackId;

  /// When the first is decoded.
  final int start;

  /// Where the first lies: in a piece counted from the start of its fragment, and in a file from the start of that.
  final int offset;
  final Uint32List sizes;
  final Uint32List durations;

  /// How much later each is shown than decoded.
  final Int32List shifts;

  /// Those with a 1 need none before them.
  final Uint8List keys;

  int get length => sizes.length;

  bool get isEmpty => sizes.isEmpty;

  /// When the last one is over.
  int get end => timeOf(length);

  /// When the one at [index] is decoded.
  int timeOf(int index) => durations.take(index).fold(start, (sum, duration) => sum + duration);

  /// Those before the one at [end].
  SampleRun until(int end) => SampleRun(
    trackId: trackId,
    start: start,
    offset: offset,
    sizes: Uint32List.sublistView(sizes, 0, end),
    durations: Uint32List.sublistView(durations, 0, end),
    shifts: Int32List.sublistView(shifts, 0, end),
    keys: Uint8List.sublistView(keys, 0, end),
  );

  /// Those from [first] on, which begin at another time and may lie somewhere else.
  SampleRun from(int first, {required int start, int moved = 0}) => SampleRun(
    trackId: trackId,
    start: start,
    offset: sizes.take(first).fold(offset + moved, (sum, size) => sum + size),
    sizes: Uint32List.sublistView(sizes, first),
    durations: Uint32List.sublistView(durations, first),
    shifts: Int32List.sublistView(shifts, first),
    keys: Uint8List.sublistView(keys, first),
  );
}

/// The part of a piece that says what is in it.
class Mp4Fragment {
  Mp4Fragment({required this.sequence, required this.runs});

  /// Counts from 1 whenever the server begins to make pieces.
  final int sequence;
  final List<SampleRun> runs;
}

const _hasPlaceInFile = 0x1;
const _hasDescription = 0x2;
const _hasDefaultDuration = 0x8;
const _hasDefaultSize = 0x10;
const _hasDefaultFlags = 0x20;
const _hasOffset = 0x1;
const _hasFirstFlags = 0x4;
const _hasDurations = 0x100;
const _hasSizes = 0x200;
const _hasFlags = 0x400;
const _hasShifts = 0x800;
const _needsOthers = 0x10000;

/// Throws [FormatException] for what does not belong to [tracks], or lies somewhere else than right behind.
Mp4Fragment readFragment(Mp4Box moof, List<Mp4Track> tracks) => Mp4Fragment(
  sequence: BoxReader(moof.find(['mfhd'])).next(),
  runs: [
    for (final traf in moof.findAll(['traf'])) ..._readRuns(traf, tracks),
  ],
);

Iterable<SampleRun> _readRuns(Mp4Box traf, List<Mp4Track> tracks) sync* {
  final header = BoxReader(traf.find(['tfhd']));
  final id = header.next();
  final track = tracks.where((track) => track.id == id).firstOrNull;
  if (track == null || header.has(_hasPlaceInFile)) {
    throw FormatException('Track $id is not one of a stream');
  }

  if (header.has(_hasDescription)) {
    header.skip(4);
  }
  final defaults = (
    duration: header.has(_hasDefaultDuration) ? header.next() : track.defaults.duration,
    size: header.has(_hasDefaultSize) ? header.next() : track.defaults.size,
    flags: header.has(_hasDefaultFlags) ? header.next() : track.defaults.flags,
  );
  var start = BoxReader(traf.find(['tfdt'])).nextTime();
  for (final box in traf.findAll(['trun'])) {
    final run = _readRun(BoxReader(box), id, start, defaults);
    if (track.isVideo) {
      _mendFirst(run, timescale: track.timescale);
    }
    yield run;
    start = run.end;
  }
}

/// Puts the first picture where it belongs. When the times of a piece do not quite go on from the last one, ffmpeg forgets
/// when that picture is shown, and it would flash up too early among those that come before it.
///
/// Each picture is decoded when one that came earlier is shown. So the last time of that kind at which no other picture is
/// shown is the one that was lost.
void _mendFirst(SampleRun run, {required int timescale}) {
  final decodedAt = [run.start];
  for (final duration in run.durations) {
    decodedAt.add(decodedAt.last + duration);
  }
  final shownAt = [for (var i = 1; i < run.length; i++) decodedAt[i] + run.shifts[i]]..sort();
  final rounding = timescale * _timeRounding.inMicroseconds ~/ Duration.microsecondsPerSecond;
  bool isSame(int? time, int other) => time != null && (time - other).abs() <= rounding;
  var after = shownAt.length;
  for (var i = run.length - 2; i >= 0; i--) {
    while (after > 0 && shownAt[after - 1] >= decodedAt[i + 1] - rounding) {
      after--;
    }
    final isShownNext = isSame(shownAt.elementAtOrNull(after), decodedAt[i + 1]);
    if (!isShownNext) {
      return;
    }

    if (!isSame(after > 0 ? shownAt[after - 1] : null, decodedAt[i])) {
      if (!isSame(run.start + run.shifts.first, decodedAt[i])) {
        run.shifts.first = decodedAt[i] - run.start;
      }
      return;
    }
  }
}

/// How far two times can be apart that were the same before they were counted in other units.
const _timeRounding = Duration(milliseconds: 2);

SampleRun _readRun(BoxReader reader, int trackId, int start, SampleDefaults defaults) {
  final count = reader.next();
  if (!reader.has(_hasOffset)) {
    throw const FormatException('Does not say where its samples are');
  }

  final offset = reader.nextSigned();
  final firstFlags = reader.has(_hasFirstFlags) ? reader.next() : null;
  final run = SampleRun(
    trackId: trackId,
    start: start,
    offset: offset,
    sizes: Uint32List(count),
    durations: Uint32List(count),
    shifts: Int32List(count),
    keys: Uint8List(count),
  );
  for (var i = 0; i < count; i++) {
    run.durations[i] = reader.has(_hasDurations) ? reader.next() : defaults.duration;
    run.sizes[i] = reader.has(_hasSizes) ? reader.next() : defaults.size;
    final own = reader.has(_hasFlags) ? reader.next() : defaults.flags;
    final flags = i == 0 ? firstFlags ?? own : own;
    run.keys[i] = flags & _needsOthers == 0 ? 1 : 0;
    run.shifts[i] = reader.has(_hasShifts) ? reader.nextSigned() : 0;
  }
  return run;
}
