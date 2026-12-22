import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../background.dart';
import '../constants.dart';
import '../remote_file.dart';
import 'book_exception.dart';

class ZipEntry {
  const ZipEntry({
    required this.name,
    required this.packedSize,
    required this.size,
    required this.offset,
    required this.isDeflated,
    required this.problem,
  });

  final String name;
  final int packedSize;

  /// As the archive claims, which may be wrong.
  final int size;

  /// Where its own header begins.
  final int offset;
  final bool isDeflated;

  /// Why it cannot be read, or null when it can as far as the index says.
  final BookProblem? problem;
}

/// What is needed to unpack an entry somewhere else, such as in another isolate.
class PackedEntry {
  const PackedEntry({required this.bytes, required this.isDeflated, required this.size});

  /// How many times larger a text gets, for archives that claim less than what comes out.
  static const _ratio = 4;

  final Uint8List bytes;
  final bool isDeflated;

  /// As the archive claims.
  final int size;

  /// About how many bytes there are to go through once it is unpacked.
  int get work => isDeflated ? max(size, bytes.length * _ratio) : bytes.length;

  /// Unpacks as much as can be read, and at most [limit] bytes. Broken books still show what is left of them.
  Uint8List unpack({int limit = unpackedLimit}) {
    if (!isDeflated) {
      return bytes.length <= limit ? bytes : Uint8List.sublistView(bytes, 0, limit);
    }

    final sink = _LimitedSink(limit);
    try {
      final input = ZLibDecoder(raw: true).startChunkedConversion(sink);
      // In small steps, because everything in the step that turns out to be broken is lost.
      const step = 2 * 1024;
      for (var start = 0; start < bytes.length && !sink.isFull; start += step) {
        input.add(Uint8List.sublistView(bytes, start, min(bytes.length, start + step)));
      }
      if (!sink.isFull) {
        input.close();
      }
    } on FormatException {
      // What came out so far is all there is.
    }
    return sink.take();
  }
}

/// A zip file read through its index, so that only the parts someone looks at are fetched.
class ZipArchive {
  ZipArchive._(this._source, this.entries);

  static const _endMark = 0x06054b50;
  static const _endSize = 22;
  static const _longestComment = 0xFFFF;
  static const _bigEndMark = 0x06064b50;
  static const _bigLocatorMark = 0x07064b50;
  static const _bigLocatorSize = 20;
  static const _entryMark = 0x02014b50;
  static const _entrySize = 46;
  static const _localMark = 0x04034b50;
  static const _localSize = 30;
  static const _isElsewhere = 0xFFFFFFFF;

  /// The header at an entry may carry more than the index says. This covers nearly all without asking twice.
  static const _localSlack = 512;

  /// Less than this may not be enough to unpack even the first byte.
  static const _smallestStart = 4096;

  final ByteSource _source;
  final List<ZipEntry> entries;
  late final _byName = {for (final entry in entries) entry.name.toLowerCase(): entry};

  static bool isZip(Uint8List start) => start.length > 3 && start[0] == 0x50 && start[1] == 0x4b;

  static Future<ZipArchive> open(ByteSource source) async {
    final tailStart = max(0, source.length - _endSize - _longestComment);
    final tail = ByteData.sublistView(await _readFrom(source, tailStart, source.length));
    var end = tail.lengthInBytes - _endSize;
    while (end >= 0 && tail.getUint32(end, Endian.little) != _endMark) {
      end--;
    }
    if (end < 0) {
      throw const BookException(BookProblem.damaged, 'The archive has no index');
    }

    var size = tail.getUint32(end + 12, Endian.little);
    var offset = tail.getUint32(end + 16, Endian.little);
    var directoryEnd = tailStart + end;
    final locator = end - _bigLocatorSize;
    if (locator >= 0 && tail.getUint32(locator, Endian.little) == _bigLocatorMark) {
      final at = tail.getUint64(locator + 8, Endian.little);
      final big = ByteData.sublistView(await _readFrom(source, at, at + 56));
      if (big.getUint32(0, Endian.little) == _bigEndMark) {
        size = big.getUint64(40, Endian.little);
        offset = big.getUint64(48, Endian.little);
        directoryEnd = at;
      }
    }
    if (size > archiveDirectoryLimit || size > directoryEnd) {
      throw BookException(BookProblem.damaged, 'The index of the archive claims $size bytes');
    }

    // Something may have been put in front of the archive, which moves everything.
    final start = directoryEnd - size;
    final directory = await _readFrom(source, start, directoryEnd);
    final entries = await runHeavy(size, () => _readDirectory(directory, shift: max(0, start - offset)));
    return ZipArchive._(source, entries);
  }

  /// Forgives different capitals, because authors on Windows never notice them.
  ZipEntry? find(String name) => _byName[name.toLowerCase()];

  Future<PackedEntry> readPacked(ZipEntry entry) => _readPart(entry, entry.packedSize);

  Future<Uint8List> read(ZipEntry entry) async {
    final packed = await readPacked(entry);
    return packed.isDeflated ? runHeavy(packed.work, packed.unpack) : packed.bytes;
  }

  /// The first [size] bytes or fewer, without fetching the rest.
  Future<Uint8List> readStart(ZipEntry entry, int size) async {
    final packed = await _readPart(entry, min(entry.packedSize, max(size, _smallestStart)));
    return packed.unpack(limit: size);
  }

  Future<PackedEntry> _readPart(ZipEntry entry, int size) async {
    if (entry.problem case final BookProblem problem) {
      throw BookException(problem, '${entry.name} cannot be unpacked');
    }

    final guess = entry.offset + _localSize + utf8.encode(entry.name).length + _localSlack + size;
    final bytes = await _readFrom(_source, entry.offset, min(_source.length, guess));
    if (bytes.length < _localSize || ByteData.sublistView(bytes).getUint32(0, Endian.little) != _localMark) {
      throw BookException(BookProblem.damaged, '${entry.name} is not where the index says');
    }

    final header = ByteData.sublistView(bytes);
    final start = _localSize + header.getUint16(26, Endian.little) + header.getUint16(28, Endian.little);
    final end = start + size;
    return PackedEntry(
      isDeflated: entry.isDeflated,
      size: entry.size,
      bytes: end <= bytes.length
          ? Uint8List.sublistView(bytes, start, end)
          : await _readFrom(_source, entry.offset + start, min(_source.length, entry.offset + end)),
    );
  }

  static Future<Uint8List> _readFrom(ByteSource source, int start, int end) async {
    try {
      return await source.read(start, end);
    } on DamagedFile catch (error) {
      throw BookException(BookProblem.damaged, error.reason);
    }
  }

  static List<ZipEntry> _readDirectory(Uint8List bytes, {required int shift}) {
    final data = ByteData.sublistView(bytes);
    final entries = <ZipEntry>[];
    var at = 0;
    while (at + _entrySize <= bytes.length && data.getUint32(at, Endian.little) == _entryMark) {
      final flags = data.getUint16(at + 8, Endian.little);
      final method = data.getUint16(at + 10, Endian.little);
      final nameEnd = at + _entrySize + data.getUint16(at + 28, Endian.little);
      final extraEnd = nameEnd + data.getUint16(at + 30, Endian.little);
      if (extraEnd > bytes.length || entries.length >= archiveEntryLimit) {
        break;
      }

      final sizes = _readSizes(data, at, nameEnd, extraEnd);
      final name = _decodeName(Uint8List.sublistView(bytes, at + _entrySize, nameEnd));
      if (!name.endsWith('/')) {
        entries.add(
          ZipEntry(
            name: name,
            packedSize: sizes.packed,
            size: sizes.unpacked,
            offset: sizes.offset + shift,
            isDeflated: method == 8,
            problem: switch (null) {
              _ when flags & 1 != 0 => BookProblem.protected,
              // Dart reads the largest numbers as negative ones.
              _ when min(min(sizes.packed, sizes.unpacked), sizes.offset) < 0 => BookProblem.damaged,
              _ when method != 0 && method != 8 || sizes.packed > wholeFileLimit => BookProblem.unsupported,
              _ => null,
            },
          ),
        );
      }
      at = extraEnd + data.getUint16(at + 32, Endian.little);
    }
    return entries;
  }

  /// Archives made for large files keep these numbers in an extra field.
  static ({int packed, int unpacked, int offset}) _readSizes(ByteData data, int at, int extraStart, int extraEnd) {
    var packed = data.getUint32(at + 20, Endian.little);
    var unpacked = data.getUint32(at + 24, Endian.little);
    var offset = data.getUint32(at + 42, Endian.little);
    for (var field = extraStart; field + 4 <= extraEnd;) {
      final fieldEnd = field + 4 + data.getUint16(field + 2, Endian.little);
      if (data.getUint16(field, Endian.little) == 1 && fieldEnd <= extraEnd) {
        var next = field + 4;
        int read(int value) {
          if (value != _isElsewhere || next + 8 > fieldEnd) {
            return value;
          }

          next += 8;
          return data.getUint64(next - 8, Endian.little);
        }

        unpacked = read(unpacked);
        packed = read(packed);
        offset = read(offset);
      }
      field = fieldEnd;
    }
    return (packed: packed, unpacked: unpacked, offset: offset);
  }

  static String _decodeName(Uint8List bytes) {
    String name;
    try {
      name = utf8.decode(bytes);
    } on FormatException {
      name = latin1.decode(bytes);
    }
    return name.replaceAll(r'\', '/');
  }
}

/// Stops taking bytes when it has enough, whatever an archive claims about itself.
class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this._limit);

  final int _limit;
  final _bytes = BytesBuilder();

  bool get isFull => _bytes.length >= _limit;

  @override
  void add(List<int> data) {
    final room = _limit - _bytes.length;
    if (room > 0) {
      _bytes.add(data.length <= room ? data : data.sublist(0, room));
    }
  }

  @override
  void close() {}

  Uint8List take() => _bytes.takeBytes();
}
