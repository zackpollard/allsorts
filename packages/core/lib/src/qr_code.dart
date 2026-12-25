import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// A text as a pattern of dark and light squares that a phone reads off the screen, by ISO/IEC 18004. With error
/// correction M, which gets by with up to 15 % of it unreadable.
class QrCode {
  /// Throws an [ArgumentError] for more than 2331 bytes.
  factory QrCode(String text) {
    final parts = _cut(text);
    final version = [for (var version = 1; version <= _checksPerBlock.length; version++) version].firstWhere(
      (version) => _write(parts, version).length <= _dataCodewords(version) * 8,
      orElse: () => throw ArgumentError('Text too long'),
    );
    final codewords = _spread(_fill(_write(parts, version), _dataCodewords(version)), version);
    final plans = [for (var mask = 0; mask < _masks.length; mask++) _Grid(version)..fill(codewords, mask)];
    final best = plans.reduce((best, next) => next.measureClutter() < best.measureClutter() ? next : best);
    return QrCode._(best.size, best.dark);
  }

  QrCode._(this.size, this._dark);

  /// How much light space has to be around it, in squares, for a phone to find it.
  static const margin = 4;

  /// How many squares wide and high it is.
  final int size;
  final Uint8List _dark;

  bool isDark(int x, int y) => _dark[y * size + x] == 1;
}

/// The error correction of level M, for each version from 1 on.
const _checksPerBlock = [
  10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, //
  26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28,
];
const _blocks = [
  1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, //
  17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49,
];
const _levelM = 0;

/// Which squares are turned over, so that nothing in the text looks like the marks a phone searches for.
final _masks = <bool Function(int x, int y)>[
  (x, y) => (x + y).isEven,
  (x, y) => y.isEven,
  (x, y) => x % 3 == 0,
  (x, y) => (x + y) % 3 == 0,
  (x, y) => (x ~/ 3 + y ~/ 2).isEven,
  (x, y) => x * y % 2 + x * y % 3 == 0,
  (x, y) => (x * y % 2 + x * y % 3).isEven,
  (x, y) => ((x + y) % 2 + x * y % 3).isEven,
];

int _codewords(int version) {
  final places = _findMarks(version).length;
  final marks = places == 0 ? 0 : 25 * places * places - 10 * places - 55;
  return ((16 * version + 128) * version + 64 - marks - (version < 7 ? 0 : 36)) ~/ 8;
}

int _dataCodewords(int version) => _codewords(version) - _checksPerBlock[version - 1] * _blocks[version - 1];

/// Where the small marks stand, across and down alike.
List<int> _findMarks(int version) {
  if (version == 1) {
    return const [];
  }

  final count = version ~/ 7 + 2;
  final last = version * 4 + 10;
  final step = version == 32 ? 26 : (last - 6 + (count - 1) * 2 - 1) ~/ ((count - 1) * 2) * 2;
  return [6, for (var i = count - 2; i >= 0; i--) last - i * step];
}

/// How what follows is written.
enum _Writing {
  digits(1, [10, 12, 14]),
  bytes(4, [8, 16, 16]);

  const _Writing(this.sign, this._lengthBits);

  final int sign;
  final List<int> _lengthBits;

  int lengthBitsIn(int version) => _lengthBits[version < 10 ? 0 : (version < 27 ? 1 : 2)];
}

typedef _Part = ({_Writing writing, int length, List<int> bits});

/// Digits take less than half the room when they are written as numbers. Each change of the writing costs some of that,
/// so only long ones are.
final _runs = RegExp(r'(\d{10,})|((?!\d{10}).)+', dotAll: true);

List<_Part> _cut(String text) => [
  for (final run in _runs.allMatches(text)) run[1] == null ? _writeBytes(utf8.encode(run[0]!)) : _writeDigits(run[0]!),
];

_Part _writeBytes(List<int> bytes) =>
    (writing: _Writing.bytes, length: bytes.length, bits: [for (final byte in bytes) ..._toBits(byte, 8)]);

/// Three digits at a time, in ten bits.
_Part _writeDigits(String digits) => (
  writing: _Writing.digits,
  length: digits.length,
  bits: [
    for (final group in RegExp('.{1,3}').allMatches(digits)) ..._toBits(int.parse(group[0]!), 1 + 3 * group[0]!.length),
  ],
);

List<int> _write(List<_Part> parts, int version) => [
  for (final (:writing, :length, :bits) in parts) ...[
    ..._toBits(writing.sign, 4),
    ..._toBits(length, writing.lengthBitsIn(version)),
    ...bits,
  ],
];

/// The [bits] in bytes, filled up to what there is room for.
Uint8List _fill(List<int> bits, int length) {
  bits.addAll(List.filled(min(4, length * 8 - bits.length), 0));
  bits.addAll(List.filled(-bits.length % 8, 0));

  const filling = [0xec, 0x11];
  final used = bits.length ~/ 8;
  return Uint8List.fromList([
    for (var i = 0; i < used; i++) bits.skip(i * 8).take(8).fold(0, (value, bit) => value << 1 | bit),
    for (var i = used; i < length; i++) filling[(i - used) % 2],
  ]);
}

Iterable<int> _toBits(int value, int count) => [for (var i = count - 1; i >= 0; i--) value >> i & 1];

/// Cuts [data] into blocks with checks of their own and deals them out in turn, so that a stain hits a little of each.
Uint8List _spread(Uint8List data, int version) {
  final count = _blocks[version - 1];
  final checks = _checksPerBlock[version - 1];
  final short = data.length ~/ count;
  final shortBlocks = count - data.length % count;
  final blocks = [
    for (var i = 0; i < count; i++)
      Uint8List.sublistView(data, i * short + max(0, i - shortBlocks), (i + 1) * short + max(0, i + 1 - shortBlocks)),
  ];
  final corrections = [for (final block in blocks) _correct(block, checks)];
  return Uint8List.fromList([
    for (var i = 0; i <= short; i++)
      for (final block in blocks)
        if (i < block.length) block[i],
    for (var i = 0; i < checks; i++)
      for (final correction in corrections) correction[i],
  ]);
}

/// What is left of [block] after dividing it by the generator, as Reed and Solomon do it.
Uint8List _correct(Uint8List block, int checks) {
  var generator = [1];
  for (var i = 0, root = 1; i < checks; i++, root = _multiply(root, 2)) {
    generator = [
      for (var j = 0; j <= generator.length; j++)
        (j < generator.length ? generator[j] : 0) ^ (j > 0 ? _multiply(generator[j - 1], root) : 0),
    ];
  }

  final rest = Uint8List(block.length + checks)..setAll(0, block);
  for (var i = 0; i < block.length; i++) {
    final factor = rest[i];
    for (var j = 0; j < generator.length; j++) {
      rest[i + j] ^= _multiply(generator[j], factor);
    }
  }
  return Uint8List.sublistView(rest, block.length);
}

/// In the field of 256 numbers that the standard counts in.
int _multiply(int a, int b) {
  var product = 0;
  for (var bit = 7; bit >= 0; bit--) {
    product = product << 1 ^ (product >> 7) * 0x11d;
    product ^= (b >> bit & 1) * a;
  }
  return product;
}

class _Grid {
  _Grid(this._version) : size = _version * 4 + 17 {
    _drawMarks();
  }

  final int _version;
  final int size;
  late final dark = Uint8List(size * size);

  /// Squares that hold no text.
  late final _taken = Uint8List(size * size);

  void fill(Uint8List codewords, int mask) {
    _drawFormat(mask);
    _drawVersion();
    final bits = [for (final codeword in codewords) ..._toBits(codeword, 8)];
    final isTurned = _masks[mask];
    var next = 0;
    // Up and down again in strips two wide, from the right. The column with the timing does not count.
    for (var right = size - 1, isUp = true; right > 0; right -= 2, isUp = !isUp) {
      if (right == 6) {
        right--;
      }
      for (var row = 0; row < size; row++) {
        final y = isUp ? size - 1 - row : row;
        for (final x in [right, right - 1]) {
          if (_taken[y * size + x] == 0) {
            final bit = next < bits.length ? bits[next++] : 0;
            dark[y * size + x] = bit ^ (isTurned(x, y) ? 1 : 0);
          }
        }
      }
    }
  }

  /// How hard it would be to read, by the four rules of the standard. Lower is better.
  int measureClutter() {
    var clutter = 0;
    for (var line = 0; line < size; line++) {
      clutter += _measureLine([for (var x = 0; x < size; x++) dark[line * size + x]]);
      clutter += _measureLine([for (var y = 0; y < size; y++) dark[y * size + line]]);
    }
    for (var y = 0; y < size - 1; y++) {
      for (var x = 0; x < size - 1; x++) {
        final at = y * size + x;
        final sum = dark[at] + dark[at + 1] + dark[at + size] + dark[at + size + 1];
        clutter += sum % 4 == 0 ? 3 : 0;
      }
    }
    final share = dark.fold(0, (sum, square) => sum + square) * 100 / dark.length;
    return clutter + (share - 50).abs() ~/ 5 * 10;
  }

  static final _runs = RegExp('0{5,}|1{5,}');
  static final _lookalikes = RegExp('(?=00001011101|10111010000)');

  int _measureLine(List<int> squares) {
    final line = squares.join();
    final runs = _runs.allMatches(line).fold(0, (sum, run) => sum + run.end - run.start - 2);
    return runs + _lookalikes.allMatches(line).length * 40;
  }

  void _drawMarks() {
    for (var i = 0; i < size; i++) {
      _put(i, 6, i.isEven);
      _put(6, i, i.isEven);
    }
    for (final (x, y) in [(3, 3), (size - 4, 3), (3, size - 4)]) {
      _drawRings(x, y, radius: 4);
    }
    final places = _findMarks(_version);
    for (final x in places) {
      for (final y in places) {
        final isInCorner = x == 6 && (y == 6 || y == places.last) || x == places.last && y == 6;
        if (!isInCorner) {
          _drawRings(x, y, radius: 2);
        }
      }
    }
  }

  /// Dark in the middle, then a light ring and a dark one, and a light one again if [radius] reaches that far.
  void _drawRings(int x, int y, {required int radius}) {
    for (var dy = -radius; dy <= radius; dy++) {
      for (var dx = -radius; dx <= radius; dx++) {
        final distance = max(dx.abs(), dy.abs());
        if (x + dx >= 0 && x + dx < size && y + dy >= 0 && y + dy < size) {
          _put(x + dx, y + dy, radius == 2 ? distance != 1 : distance != 2 && distance != 4);
        }
      }
    }
  }

  /// Which mask and how much correction, twice.
  void _drawFormat(int mask) {
    final data = _levelM << 3 | mask;
    final bits = (data << 10 | _remainder(data, 0x537, 10)) ^ 0x5412;
    for (var i = 0; i < 15; i++) {
      final bit = bits >> i & 1 == 1;
      final (x, y) = switch (i) {
        < 6 => (8, i),
        < 8 => (8, i + 1),
        8 => (7, 8),
        _ => (14 - i, 8),
      };
      _put(x, y, bit);
      i < 8 ? _put(size - 1 - i, 8, bit) : _put(8, size - 15 + i, bit);
    }
    _put(8, size - 8, true);
  }

  void _drawVersion() {
    if (_version < 7) {
      return;
    }

    final bits = _version << 12 | _remainder(_version, 0x1f25, 12);
    for (var i = 0; i < 18; i++) {
      final (along, across) = (i ~/ 3, size - 11 + i % 3);
      _put(along, across, bits >> i & 1 == 1);
      _put(across, along, bits >> i & 1 == 1);
    }
  }

  /// Of [data] with [length] zeros behind it, divided by [generator] without carrying.
  static int _remainder(int data, int generator, int length) {
    var rest = data;
    for (var i = 0; i < length; i++) {
      rest = rest << 1 ^ (rest >> (length - 1)) * generator;
    }
    return rest;
  }

  void _put(int x, int y, bool isDark) {
    dark[y * size + x] = isDark ? 1 : 0;
    _taken[y * size + x] = 1;
  }
}
