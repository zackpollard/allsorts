import 'dart:typed_data';

/// One thing in a certificate, which may hold others (X.690). It has only one way to be written, and everything else is a
/// [FormatException]: what two readers understand differently has no place in something signed.
class Der {
  const Der._(this.tag, this.content, this.whole);

  /// Of the only thing in [data].
  factory Der.read(Uint8List data) => switch (readAll(data)) {
    [final Der only] => only,
    _ => throw const FormatException('Not one thing'),
  };

  static List<Der> readAll(Uint8List data) {
    final found = <Der>[];
    var at = 0;
    while (at < data.length) {
      final one = _readAt(data, at);
      found.add(one);
      at += one.whole.length;
    }
    return found;
  }

  static Der _readAt(Uint8List data, int start) {
    var at = start;
    int next() => at < data.length ? data[at++] : throw const FormatException('Cut off');
    final tag = next();
    if (tag & _longTag == _longTag) {
      throw const FormatException('Unknown kind');
    }

    final first = next();
    var length = first;
    if (first >= _longLength) {
      length = 0;
      final digits = first - _longLength;
      if (digits == 0 || digits > _mostDigits) {
        throw const FormatException('Length without an end');
      }

      for (var i = 0; i < digits; i++) {
        length = length << 8 | next();
      }
      if (length < _longLength || length >> 8 * (digits - 1) == 0) {
        throw const FormatException('Length longer than it has to be');
      }
    }
    if (length > data.length - at) {
      throw const FormatException('Cut off');
    }

    return Der._(tag, Uint8List.sublistView(data, at, at + length), Uint8List.sublistView(data, start, at + length));
  }

  static const boolean = 0x01, integer = 0x02, bits = 0x03, bytes = 0x04, name = 0x06, sequence = 0x30;
  static const shortTime = 0x17, longTime = 0x18;

  /// Has a meaning of its own in each place, as a field that may be left out.
  static int field(int number) => 0xa0 | number;

  static const _longTag = 0x1f, _longLength = 0x80, _mostDigits = 3;

  final int tag;
  final Uint8List content;

  /// With its kind and length.
  final Uint8List whole;

  /// What this is when it is of the kind [tag].
  Uint8List as(int tag) => this.tag == tag ? content : throw FormatException('Not of the kind expected', this.tag);

  List<Der> get parts => readAll(as(sequence));

  /// For what always has [count] parts.
  List<Der> split(int count) {
    final parts = this.parts;
    return parts.length == count ? parts : throw FormatException('Not $count parts', parts.length);
  }

  bool get flag => switch (as(boolean)) {
    [0xff] => true,
    [0x00] => false,
    _ => throw const FormatException('Neither yes nor no'),
  };

  /// One that is not below zero.
  BigInt get number {
    final digits = as(integer);
    if (digits.isEmpty || digits[0] >= 0x80 || (digits.length > 1 && digits[0] == 0 && digits[1] < 0x80)) {
      throw const FormatException('Not a number from zero up');
    }

    return readNumber(digits);
  }

  /// Bits that fill whole bytes.
  Uint8List get wholeBits => switch (as(bits)) {
    [0, ...] => Uint8List.sublistView(content, 1),
    _ => throw const FormatException('Bits that fill no bytes'),
  };

  /// In UTC and with seconds, as certificates have to have it.
  DateTime get time {
    final digits = String.fromCharCodes(content);
    final match = _time.firstMatch(digits);
    if (match == null || match[1]!.length != (tag == longTime ? 4 : 2) || (tag != longTime && tag != shortTime)) {
      throw const FormatException('Not a time');
    }

    final [year, month, day, hour, minute, second] = [for (var i = 1; i <= 6; i++) int.parse(match[i]!)];
    // Short ones are from 1950 to 2049.
    final century = tag == longTime ? 0 : (year < 50 ? 2000 : 1900);
    return DateTime.utc(century + year, month, day, hour, minute, second);
  }

  static final _time = RegExp(r'^(\d{2}|\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$');
}

bool isSame(List<int> bytes, List<int> others) =>
    bytes.length == others.length && bytes.indexed.every((byte) => byte.$2 == others[byte.$1]);

/// The number that [bytes] are, the largest digit first.
BigInt readNumber(Uint8List bytes) => bytes.isEmpty
    ? BigInt.zero
    : BigInt.parse([for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join(), radix: 16);
