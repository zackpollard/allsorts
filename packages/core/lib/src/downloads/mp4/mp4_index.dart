import 'dart:math';
import 'dart:typed_data';

import 'mp4_boxes.dart';
import 'mp4_fragment.dart';
import 'track_samples.dart';

/// The list of all samples, with which a file that was put together from pieces is one like any other. [head] is what
/// the server said before the first piece.
Uint8List writeIndex(Mp4Box head, List<TrackSamples> tracks) {
  final header = head.find(['mvhd']);
  final perSecond = readTimescale(header);
  final present = [
    for (final samples in tracks)
      if (!samples.isEmpty) _TrackIndex(samples, perSecond),
  ];
  return writeBox('moov', (moov) {
    moov.addBytes(_withDuration(header, present.map((track) => track.duration).reduce(max)));
    for (final track in present) {
      moov.addBytes(track.write());
    }
  });
}

/// How much of a track follows without a bit of another one between, for players that read that much at once.
const _chunkLength = Duration(seconds: 1);

/// The same box about something that is this long.
Uint8List _withDuration(Mp4Box box, int duration) {
  final reader = BoxReader(box);
  final times = [reader.nextTime(), reader.nextTime()];
  // Those of tracks have a number and an empty field here, and the others say how long a unit is.
  final facts = [reader.next(), if (box.type == 'tkhd') reader.next()];
  reader.nextTime();
  final isLong = isLongValue(duration);
  return writeBox(box.type, (box) {
    void addTime(int time) => isLong ? box.add64(time) : box.add32(time);
    box.addVersion(isLong ? 1 : 0, reader.flags);
    times.forEach(addTime);
    box.addAll32(facts);
    addTime(duration);
    box.addBytes(reader.rest);
  });
}

class _TrackIndex {
  _TrackIndex(this._samples, this._perSecond) {
    var time = 0;
    int? first;
    for (final run in _samples.runs) {
      for (var i = 0; i < run.length; i++) {
        final shownAt = time + run.shifts[i];
        first = min(first ?? shownAt, shownAt);
        _shownUntil = max(_shownUntil, shownAt + run.durations[i]);
        time += run.durations[i];
      }
    }
    _shownFrom = max(first ?? 0, _hidden);
  }

  final TrackSamples _samples;

  /// The units of the file itself.
  final int _perSecond;

  /// In the units of the track, where the first sample is decoded at 0.
  int _shownUntil = 0;
  late final int _shownFrom;

  /// Where the film begins. When that is negative, the track begins later.
  int get _hidden => _samples.track.delay - _samples.start;

  /// Said on its own. Players that find nothing at the beginning would show the first picture there, before its sound.
  int get _wait => _scale(_shownFrom - _hidden);

  int get _shown => _scale(_shownUntil - _shownFrom);

  int get duration => _wait + _shown;

  int _scale(int units) => units * _perSecond ~/ _samples.track.timescale;

  Uint8List write() {
    final media = _samples.track.box.find(['mdia']);
    return writeBox('trak', (trak) {
      trak
        ..addBytes(_withDuration(_samples.track.box.find(['tkhd']), duration))
        ..addBytes(writeBox('edts', (edits) => edits.addBytes(writeBox('elst', _writeEdits))))
        ..addBytes(
          writeBox('mdia', (mdia) {
            for (final box in media.children) {
              mdia.addBytes(switch (box.type) {
                'mdhd' => _withDuration(box, _shownUntil),
                'minf' => _writeInformation(box),
                _ => box.bytes,
              });
            }
          }),
        );
    });
  }

  void _writeEdits(BoxWriter list) {
    const atNormalSpeed = 1 << 16;
    final edits = [
      if (_wait > 0) [_wait, -1],
      [_shown, _shownFrom],
    ];
    list
      ..addVersion(0)
      ..add32(edits.length);
    for (final edit in edits) {
      list.addAll32([...edit, atNormalSpeed]);
    }
  }

  Uint8List _writeInformation(Mp4Box information) => writeBox('minf', (minf) {
    for (final box in information.children) {
      minf.addBytes(box.type == 'stbl' ? _writeTables(box.find(['stsd'])) : box.bytes);
    }
  });

  Uint8List _writeTables(Mp4Box description) {
    final runs = _samples.runs;
    final shifts = _pack(runs.expand((run) => run.shifts));
    final keys = [
      for (final (index, key) in runs.expand((run) => run.keys).indexed)
        if (key == 1) index + 1,
    ];
    final sizes = [for (final run in runs) ...run.sizes];
    final chunks = _listChunks();
    final isFar = isLongValue(chunks.last.offset);
    return writeBox('stbl', (stbl) {
      void add(String type, List<int> values, {int version = 0}) => stbl.addBytes(
        writeBox(type, (box) {
          box
            ..addVersion(version)
            ..addAll32(values);
        }),
      );
      stbl.addBytes(description.bytes);
      final durations = _pack(runs.expand((run) => run.durations));
      add('stts', [durations.length ~/ 2, ...durations]);
      if (shifts.length > 2 || shifts[1] != 0) {
        add('ctts', [
          shifts.length ~/ 2,
          ...shifts,
        ], version: runs.any((run) => run.shifts.any((shift) => shift < 0)) ? 1 : 0);
      }
      if (keys.length < sizes.length) {
        add('stss', [keys.length, ...keys]);
      }
      add('stsc', _packChunks(chunks));
      add('stsz', [0, sizes.length, ...sizes]);
      add(isFar ? 'co64' : 'stco', [
        chunks.length,
        for (final (:offset, count: _) in chunks) ...isFar ? [offset >>> 32, offset & 0xffffffff] : [offset],
      ]);
      if (_isOverlapping(description)) {
        _writeOverlap(sizes.length).forEach(stbl.addBytes);
      }
    });
  }

  /// Whether each sample is only right with what came out of the one before it, as with AAC.
  static bool _isOverlapping(Mp4Box description) {
    final kinds = readBoxes((BoxReader(description)..skip(4)).rest);
    return kinds.any((kind) => kind.type == 'mp4a');
  }

  /// Says so of all [count] samples. Otherwise the players of Apple take the beginning for the lead-in of their own
  /// encoder, and leave out 44 milliseconds more than the edits say.
  static List<Uint8List> _writeOverlap(int count) {
    const oneBefore = [0xff, 0xff];
    return [
      writeBox('sgpd', (groups) {
        groups
          ..addVersion(1)
          ..addBytes(_overlap)
          ..addAll32([oneBefore.length, 1])
          ..addBytes(oneBefore);
      }),
      writeBox('sbgp', (samples) {
        samples
          ..addVersion(0)
          ..addBytes(_overlap)
          ..addAll32([1, count, 1]);
      }),
    ];
  }

  static final List<int> _overlap = 'roll'.codeUnits;

  /// How often each value follows itself, and the value.
  static List<int> _pack(Iterable<int> values) {
    final packed = <int>[];
    for (final value in values) {
      if (packed.isNotEmpty && packed.last == value) {
        packed[packed.length - 2]++;
      } else {
        packed.addAll([1, value]);
      }
    }
    return packed;
  }

  List<({int offset, int count})> _listChunks() {
    final longest = _samples.unitsOf(_chunkLength);
    final chunks = <({int offset, int count})>[];
    for (final run in _samples.runs) {
      var (offset, count, bytes, length) = (run.offset, 0, 0, 0);
      for (var i = 0; i < run.length; i++) {
        if (length >= longest) {
          chunks.add((offset: offset, count: count));
          (offset, count, bytes, length) = (offset + bytes, 0, 0, 0);
        }
        count++;
        bytes += run.sizes[i];
        length += run.durations[i];
      }
      chunks.add((offset: offset, count: count));
    }
    return chunks;
  }

  /// From which chunk on there is another number of samples in each, and all of them with the first description.
  static List<int> _packChunks(List<({int offset, int count})> chunks) {
    final packed = <int>[];
    for (final (index, chunk) in chunks.indexed) {
      if (packed.isEmpty || packed[packed.length - 2] != chunk.count) {
        packed.addAll([index + 1, chunk.count, 1]);
      }
    }
    return [packed.length ~/ 3, ...packed];
  }
}
