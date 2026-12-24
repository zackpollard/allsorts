import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import 'constants.dart';
import 'ports.dart';

/// Something in a file is not where it should be.
class DamagedFile implements Exception {
  const DamagedFile(this.reason);

  final String reason;

  @override
  String toString() => 'Damaged file: $reason';
}

/// A file that can be read in parts.
abstract interface class ByteSource {
  int get length;

  /// The bytes from [start] up to [end]. Throws [DamagedFile] when they are not all there.
  Future<Uint8List> read(int start, int end);
}

/// A file on the server, fetched only where it is needed. Remembers what it read last, because
/// files are read in many small steps close together.
class RemoteFile implements ByteSource {
  RemoteFile._(this._reader, this._client, this._address);

  final FileReader _reader;
  final JellyfinClient _client;
  final Uri Function() _address;
  final _blocks = LinkedHashMap<int, Uint8List>();
  late final bool _isHere = _reader.isHere(_address());
  Uint8List? _whole;

  @override
  late final int length;

  /// The one at [address], which is asked for every time because the server of [client] may have several.
  static Future<RemoteFile> open(FileReader reader, Uri Function() address, {required JellyfinClient client}) async {
    final file = RemoteFile._(reader, client, address);
    final first = await file._ask(0, fileBlockBytes);
    file.length = first.total;
    if (!file._keepWhole(first)) {
      file._split(first, 0, min(first.total, first.bytes.length)).forEach(file._remember);
    }
    return file;
  }

  @override
  Future<Uint8List> read(int start, int end) async {
    if (start < 0 || end < start || end > length) {
      throw DamagedFile('Asked for $start to $end of $length');
    }

    if (start == end) {
      return Uint8List(0);
    }

    if (_whole case final Uint8List whole) {
      return Uint8List.sublistView(whole, start, end);
    }

    // Large pieces are read once. Keeping them would push out everything else.
    if (end - start > fileBlockBytes * 2) {
      return _slice(await _fetch(start, end), start, end);
    }

    final first = start ~/ fileBlockBytes;
    final last = max(first, (end - 1) ~/ fileBlockBytes);
    // Held here too, because another read may make room for itself while this one waits.
    final blocks = {for (var block = first; block <= last; block++) block: _blocks.remove(block)};
    final missing = blocks.keys.where((block) => blocks[block] == null).toList();
    if (missing.isNotEmpty) {
      final missingStart = missing.first * fileBlockBytes;
      final missingEnd = min(length, (missing.last + 1) * fileBlockBytes);
      final part = await _fetch(missingStart, missingEnd);
      if (_whole != null) {
        return read(start, end);
      }

      blocks.addAll(_split(part, missingStart, missingEnd));
    }
    final result = BytesBuilder(copy: false);
    for (final MapEntry(key: block, value: bytes) in blocks.entries) {
      final offset = block * fileBlockBytes;
      result.add(Uint8List.sublistView(bytes!, max(0, start - offset), min(bytes.length, end - offset)));
      _remember(block, bytes);
    }
    return result.takeBytes();
  }

  Future<FilePart> _ask(int start, int end) {
    Future<FilePart> read() => _reader.read(_address(), authorization: _client.authorization, start: start, end: end);
    return _isHere ? read() : _client.route.reach(read);
  }

  Future<FilePart> _fetch(int start, int end) async {
    final part = await _ask(start, end);
    if (part.start > start || part.start + part.bytes.length < end) {
      throw DamagedFile('Got ${part.bytes.length} bytes for $start to $end');
    }

    _keepWhole(part);
    return part;
  }

  Uint8List _slice(FilePart part, int start, int end) =>
      Uint8List.sublistView(part.bytes, start - part.start, end - part.start);

  bool _keepWhole(FilePart part) {
    if (part.start > 0 || part.bytes.length < length) {
      return false;
    }

    _whole = part.bytes;
    _blocks.clear();
    return true;
  }

  Map<int, Uint8List> _split(FilePart part, int start, int end) => {
    for (var block = start; block < end; block += fileBlockBytes)
      block ~/ fileBlockBytes: _slice(part, block, min(end, block + fileBlockBytes)),
  };

  void _remember(int block, Uint8List bytes) {
    _blocks.remove(block);
    _blocks[block] = bytes;
    if (_blocks.length > fileBlocksKept) {
      _blocks.remove(_blocks.keys.first);
    }
  }
}
