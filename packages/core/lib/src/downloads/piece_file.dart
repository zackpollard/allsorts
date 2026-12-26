import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../background.dart';
import '../playback/size_guess.dart';
import '../playback/stream_facts.dart';
import '../ports.dart';
import 'mp4/mp4_boxes.dart';
import 'mp4/mp4_fragment.dart';
import 'mp4/mp4_index.dart';
import 'mp4/piece_joiner.dart';
import 'mp4/sample_kind.dart';

/// An MP4 file that is put together from the pieces a server makes of a video.
///
/// All that comes goes behind what there is, and nothing is changed afterwards. The list of all samples, which such a
/// file has to have, is the last thing in it. Until then there are notes in boxes that players pass over: what the
/// server has sent before the first piece, and before the pictures and the sound of each what they consist of. So a
/// break costs the piece it was in and no more, also when the app was ended.
class PieceFile {
  PieceFile._(this._folder, this._name, this._head, this._size)
    : _joiner = PieceJoiner(readTracks(readBoxes(_head).single));

  /// Goes on with a file that is not whole yet. Null when there is none, or nothing to go on with.
  static Future<PieceFile?> recall(DownloadFolder folder, String name) async {
    final size = await folder.getSize(name) ?? 0;
    try {
      return size == 0 ? null : await _recall(folder, name, size);
    } on FormatException {
      return null;
    }
  }

  static Future<PieceFile?> _recall(DownloadFolder folder, String name, int size) async {
    // Null for one that was cut off.
    Future<BoxHeader?> look(int at) async {
      final header = readBoxHeader(await folder.read(name, at, min(size, at + longestBoxHeader)));
      return header == null || at + header.length > size ? null : header;
    }

    final kind = await look(0);
    final note = kind == null ? null : await look(kind.length);
    if (kind == null || note == null) {
      return null;
    }

    final start = kind.length + note.length;
    final head = renameBox(await folder.read(name, kind.length, start), _index);
    final file = PieceFile._(folder, name, head, start);
    while (!file._isWhole) {
      final at = file._size;
      final note = await look(at);
      if (note?.type == _index) {
        file
          .._isWhole = true
          .._size += note!.length;
        continue;
      }

      if (note == null) {
        break;
      }

      final reader = BoxReader(readBoxes(await folder.read(name, at, at + note.length)).single);
      if (reader.version == _ofConversion) {
        file
          .._conversion = latin1.decode(reader.rest)
          .._size += note.length;
        continue;
      }

      final data = await look(at + note.length);
      if (data == null) {
        break;
      }

      file._joiner.add(_readSamples(reader));
      file._size += note.length + data.length;
    }
    if (file._size < size) {
      await folder.cut(name, file._size);
    }
    return file;
  }

  /// Begins with [head], which is all that comes before the first piece. Throws [FormatException] when that is something
  /// else.
  static Future<PieceFile> begin(DownloadFolder folder, String name, Uint8List head) async {
    final boxes = readBoxes(head);
    Uint8List find(String type) =>
        boxes.where((box) => box.type == type).firstOrNull?.bytes ?? (throw FormatException('No $type'));
    final (kind, index) = (find('ftyp'), find(_index));
    final file = PieceFile._(folder, name, index, kind.length + index.length);
    await folder.delete(name);
    await folder.append(name, Uint8List.fromList([...kind, ...renameBox(index, _passedOver)]));
    return file;
  }

  static const _index = 'moov';
  static const _data = 'mdat';
  static const _fragment = 'moof';
  static const _passedOver = 'free';

  final DownloadFolder _folder;
  final String _name;
  final Uint8List _head;
  final PieceJoiner _joiner;

  /// With what was handed out to be written.
  int _size;
  bool _isWhole = false;

  int get size => _size;

  /// Under which name the server makes the pieces, or did when the app was ended. It keeps all of them until it is told
  /// that nobody wants more.
  String? get conversion => _conversion;
  String? _conversion;

  Future<void> noteConversion(String name) async {
    final note = writeBox(_passedOver, (box) {
      box
        ..addVersion(_ofConversion)
        ..addBytes(latin1.encode(name));
    });
    await _folder.append(_name, note);
    _size += note.length;
    _conversion = name;
  }

  /// How far it goes, in the time of the video.
  Duration get endsAt => _joiner.endsAt;

  bool get isEmpty => _joiner.isEmpty;

  bool get hasPictures => _joiner.tracks.any((samples) => samples.track.isVideo);

  /// What came of it: the picture, or the sound where there is none. Null for as long as that is nothing.
  StreamFacts? get facts {
    if (isEmpty) {
      return null;
    }

    final tracks = [for (final samples in _joiner.tracks) samples.track];
    final SampleKind(:codec, size: sides) = SampleKind.of(
      tracks.where((track) => track.isVideo).firstOrNull ?? tracks.first,
    );
    return StreamFacts(
      codec: codec,
      width: sides?.width,
      height: sides?.height,
      // After a break there is more in the file than plays.
      bitrate: _isWhole ? findRate(_joiner.tracks.fold(0, (sum, samples) => sum + samples.size), endsAt) : null,
    );
  }

  /// Whether pieces that belong to [head] can go behind those that are here. They cannot when the server converts in
  /// another way by now.
  bool isOf(Uint8List head) {
    final index = readBoxes(head).where((box) => box.type == _index).firstOrNull;
    return index != null && _describe(index) == _describe(readBoxes(_head).single);
  }

  /// Whether [head] is that of a video as [address] asks for it, by its picture and its sound. Throws [FormatException].
  static bool isAskedFor(Uint8List head, Uri address) {
    final index = readBoxes(head).where((box) => box.type == _index).expand(readTracks);
    return index.every((track) {
      final asked = address.queryParameters[track.isVideo ? 'VideoCodec' : 'AudioCodec']?.split(',');
      return asked == null || asked.contains(SampleKind.of(track).codec);
    });
  }

  static String _describe(Mp4Box index) => readTracks(index).map((track) => SampleKind.of(track).facts).join(', ');

  /// Whether nothing comes any more, as far as the pieces themselves tell. See [PieceJoiner.isOver].
  bool get isOver => _isWhole || _joiner.isOver;

  /// For the next piece, which begins at [startsAt] by the list. [isSought] is for one that was asked for after a break, to
  /// find the place in it to go on from.
  PieceReader read({required Duration startsAt, bool isSought = false}) =>
      PieceReader._(this, startsAt: startsAt, isSought: isSought);

  /// Makes an ordinary file of it.
  Future<void> finish() async {
    if (_isWhole) {
      return;
    }

    final index = await _write(_head, _joiner);
    await _folder.append(_name, index);
    _size += index.length;
    _isWhole = true;
  }

  static Future<Uint8List> _write(Uint8List head, PieceJoiner joiner) {
    final count = joiner.tracks.expand((samples) => samples.runs).fold(0, (sum, run) => sum + run.length);
    return runHeavy(count * _fieldsOfSample * 4, () => writeIndex(readBoxes(head).single, joiner.tracks));
  }

  /// Size, duration, shift and whether it needs others.
  static const _fieldsOfSample = 4;

  /// What a note is about.
  static const _ofSamples = 0;
  static const _ofConversion = 1;

  static Uint8List _writeSamples(List<SampleRun> runs) => writeBox(_passedOver, (box) {
    box
      ..addVersion(_ofSamples)
      ..add32(runs.length);
    for (final run in runs) {
      box
        ..add32(run.trackId)
        ..add64(run.start)
        ..add64(run.offset)
        ..add32(run.length)
        ..addAll32(run.sizes)
        ..addAll32(run.durations)
        ..addAll32(run.shifts)
        ..addAll32(run.keys);
    }
  });

  static Iterable<SampleRun> _readSamples(BoxReader reader) sync* {
    for (var left = reader.next(); left > 0; left--) {
      final (trackId, start, offset, count) = (reader.next(), reader.nextLong(), reader.nextLong(), reader.next());
      yield SampleRun(
        trackId: trackId,
        start: start,
        offset: offset,
        sizes: reader.nextAll(Uint32List(count)),
        durations: reader.nextAll(Uint32List(count)),
        shifts: reader.nextAll(Int32List(count)),
        keys: reader.nextAll(Uint8List(count)),
      );
    }
  }
}

/// Goes through a piece as it comes.
class PieceReader {
  PieceReader._(this._file, {required Duration startsAt, required bool isSought})
    : _startsAt = startsAt,
      _isSought = isSought;

  final PieceFile _file;
  final Duration _startsAt;
  final bool _isSought;
  var _held = Uint8List(0);

  /// How much is still to come of the pictures and the sound.
  int _left = 0;

  /// What to do with the piece. Null as long as too little of it has come. There is no need for the rest of one that is
  /// not the next.
  PieceUse? get use => _use;
  PieceUse? _use;

  /// Whether nothing is missing of what has begun to come.
  bool get isWhole => _use != null && _hasData && _left == 0 && _held.isEmpty;
  bool _hasData = false;

  /// What of [piece] has to be put behind the file. Ends when nothing more of it is needed. Throws [FormatException] when
  /// that is no piece, and [ServerUnreachable] when it is cut off.
  Stream<Uint8List> read(Stream<List<int>> piece) async* {
    await for (final bytes in piece) {
      final wanted = add(bytes);
      if (wanted.isNotEmpty) {
        yield wanted;
      }
      if (_use != null && _use != PieceUse.next) {
        return;
      }
    }
    if (!isWhole) {
      throw const ServerUnreachable('A piece was cut off');
    }
  }

  /// Returns what has to be put behind the file. Throws [FormatException] when that is no piece, or not of this video.
  Uint8List add(List<int> bytes) {
    final out = BytesBuilder(copy: false);
    _held =
        (BytesBuilder(copy: false)
              ..add(_held)
              ..add(bytes))
            .takeBytes();
    while (_held.isNotEmpty) {
      if (_left > 0) {
        final count = min(_left, _held.length);
        out.add(_take(count));
        _left -= count;
        continue;
      }

      final header = readBoxHeader(_held);
      if (header == null) {
        break;
      }

      if (header.type == PieceFile._data) {
        if (_use == null || _hasData) {
          throw const FormatException('Nobody says what these samples are');
        }

        out.add(_take(header.headerLength));
        _left = header.length - header.headerLength;
        _hasData = true;
        continue;
      }

      if (_held.length < header.length) {
        break;
      }

      final box = _take(header.length);
      if (header.type == PieceFile._fragment) {
        out.add(_place(readBoxes(box).single));
        if (_use != PieceUse.next) {
          break;
        }
      }
    }
    final ready = out.takeBytes();
    _file._size += ready.length;
    return ready;
  }

  Uint8List _take(int count) {
    final taken = Uint8List.sublistView(_held, 0, count);
    _held = Uint8List.sublistView(_held, count);
    return taken;
  }

  Uint8List _place(Mp4Box moof) {
    final joiner = _file._joiner;
    final tracks = [for (final samples in joiner.tracks) samples.track];
    final (:use, :runs) = joiner.place(readFragment(moof, tracks), startsAt: _startsAt, isSought: _isSought);
    _use = use;
    if (use != PieceUse.next) {
      return Uint8List(0);
    }

    // The note is as long wherever the samples are, and they lie behind it as they did behind the fragment.
    final moved = _file._size + PieceFile._writeSamples(runs).length - moof.bytes.length;
    final placed = [for (final run in runs) run.from(0, start: run.start, moved: moved)];
    joiner.add(placed);
    return PieceFile._writeSamples(placed);
  }
}
