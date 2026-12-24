import 'dart:typed_data';

/// The parts that MP4 files are made of: a length, a name of four letters, and what is in it.
class Mp4Box {
  Mp4Box(this.bytes, {required this.type, required this.headerLength});

  /// All of it, with its header.
  final Uint8List bytes;
  final String type;
  final int headerLength;

  Uint8List get content => Uint8List.sublistView(bytes, headerLength);

  /// Those inside it, in their order.
  List<Mp4Box> get children => readBoxes(content);

  /// The one that is reached by these names. Throws [FormatException] when there is none.
  Mp4Box find(List<String> path) => findAll(path).firstOrNull ?? (throw FormatException('No ${path.join('/')}'));

  Iterable<Mp4Box> findAll(List<String> path) =>
      path.fold([this], (boxes, type) => boxes.expand((box) => box.children.where((child) => child.type == type)));
}

/// What comes before the content of a box. The lengths are in bytes, and that of the box is with its header.
typedef BoxHeader = ({String type, int headerLength, int length});

const _headerLength = 8;

/// With a length of 64 bits.
const longestBoxHeader = 16;
const _most32 = 0xffffffff;

/// Whether [value] takes a field of 64 bits.
bool isLongValue(int value) => value > _most32;

/// Null when more of the box has to be there to know. Throws [FormatException] for one that goes on for as long as the file
/// does, or that is none.
BoxHeader? readBoxHeader(Uint8List bytes) {
  if (bytes.length < _headerLength) {
    return null;
  }

  final data = ByteData.sublistView(bytes);
  final isLong = data.getUint32(0) == 1;
  if (isLong && bytes.length < longestBoxHeader) {
    return null;
  }

  final length = isLong ? data.getUint64(_headerLength) : data.getUint32(0);
  final headerLength = isLong ? longestBoxHeader : _headerLength;
  if (length < headerLength) {
    throw FormatException('A box of $length bytes');
  }

  return (type: String.fromCharCodes(bytes, 4, 8), headerLength: headerLength, length: length);
}

/// The boxes that [bytes] consist of. Throws [FormatException] when the last one is cut off.
List<Mp4Box> readBoxes(Uint8List bytes) {
  final boxes = <Mp4Box>[];
  var at = 0;
  while (at < bytes.length) {
    final header = readBoxHeader(Uint8List.sublistView(bytes, at));
    if (header == null || at + header.length > bytes.length) {
      throw const FormatException('A box is cut off');
    }

    boxes.add(
      Mp4Box(
        Uint8List.sublistView(bytes, at, at + header.length),
        type: header.type,
        headerLength: header.headerLength,
      ),
    );
    at += header.length;
  }
  return boxes;
}

/// The same box under another name.
Uint8List renameBox(Uint8List box, String type) => Uint8List.fromList(box)..setRange(4, 8, type.codeUnits);

/// Goes through a box that begins with a version and flags, as most do that have no others in them.
class BoxReader {
  BoxReader(Mp4Box box) : _data = ByteData.sublistView(box.content) {
    final start = next();
    version = start >> 24;
    flags = start & 0xffffff;
  }

  final ByteData _data;
  int _at = 0;
  late final int version;
  late final int flags;

  bool has(int flag) => flags & flag != 0;

  int next() => _data.getUint32(_move(4));

  int nextByte() => _data.getUint8(_move(1));

  int nextSigned() => _data.getInt32(_move(4));

  int nextLong() => _data.getInt64(_move(8));

  /// Times take twice the room where there is more of them.
  int nextTime() => version == 0 ? next() : nextLong();

  /// All that comes after what was read.
  Uint8List get rest => Uint8List.sublistView(_data, _at);

  /// Fills [values].
  T nextAll<T extends List<int>>(T values) {
    for (var i = 0; i < values.length; i++) {
      values[i] = next();
    }
    return values;
  }

  void skip(int count) => _move(count);

  int _move(int count) {
    if (_at + count > _data.lengthInBytes) {
      throw const FormatException('A box ends too soon');
    }

    _at += count;
    return _at - count;
  }
}

/// Puts a box together.
class BoxWriter {
  final _bytes = BytesBuilder(copy: false);

  void addBytes(List<int> bytes) => _bytes.add(bytes);

  void add32(int value) => addAll32([value]);

  void addAll32(List<int> values) {
    final data = ByteData(4 * values.length);
    for (var i = 0; i < values.length; i++) {
      data.setUint32(4 * i, values[i]);
    }
    _bytes.add(data.buffer.asUint8List());
  }

  void add64(int value) => addAll32([value >>> 32, value & _most32]);

  /// The first is the version of the box, and the rest are flags.
  void addVersion(int version, [int flags = 0]) => add32(version << 24 | flags);

  Uint8List close(String type) {
    final content = _bytes.takeBytes();
    final box = Uint8List(_headerLength + content.length)..setAll(_headerLength, content);
    box.buffer.asByteData().setUint32(0, box.length);
    return box..setRange(4, 8, type.codeUnits);
  }
}

Uint8List writeBox(String type, void Function(BoxWriter box) fill) {
  final box = BoxWriter();
  fill(box);
  return box.close(type);
}
