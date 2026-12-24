import 'dart:convert';
import 'dart:typed_data';

const _varint = 0, _long = 1, _bytes = 2, _short = 5;

/// Writes the two kinds of protobuf fields that a Chromecast knows.
class WireWriter {
  final _out = BytesBuilder();

  void number(int field, int value) {
    _write(field << 3 | _varint);
    _write(value);
  }

  void bytes(int field, List<int> data) {
    _write(field << 3 | _bytes);
    _write(data.length);
    _out.add(data);
  }

  void text(int field, String text) => bytes(field, utf8.encode(text));

  Uint8List take() => _out.takeBytes();

  void _write(int number) {
    var rest = number;
    for (; rest >= 0x80; rest >>= 7) {
      _out.addByte(rest & 0x7f | 0x80);
    }
    _out.addByte(rest);
  }
}

/// What is in a protobuf message, by the numbers of its fields. Unknown fields do no harm. Throws a [FormatException]
/// when it is damaged.
class WireFields {
  WireFields(Uint8List data) {
    final reader = _Reader(data);
    while (!reader.isAtEnd) {
      final key = reader.number();
      final Object? value = switch (key & 7) {
        _varint => reader.number(),
        _bytes => reader.bytes(reader.number()),
        _long => reader.skip(8),
        _short => reader.skip(4),
        final kind => throw FormatException('Unknown kind of field', kind),
      };
      if (value != null) {
        (_values[key >> 3] ??= []).add(value);
      }
    }
  }

  final _values = <int, List<Object>>{};

  int? number(int field) => _last(field);

  Uint8List? bytes(int field) => _last(field);

  String? text(int field) => switch (bytes(field)) {
    null => null,
    final data => utf8.decode(data),
  };

  /// Of a field that is there more than once.
  List<Uint8List> all(int field) => [...?_values[field]?.whereType<Uint8List>()];

  T? _last<T extends Object>(int field) => _values[field]?.whereType<T>().lastOrNull;
}

class _Reader {
  _Reader(this._data);

  /// Of 64 bits, seven in each.
  static const _longestNumber = 10;

  final Uint8List _data;
  int _at = 0;

  bool get isAtEnd => _at == _data.length;

  int number() {
    var value = 0;
    for (var i = 0; i < _longestNumber; i++) {
      if (isAtEnd) {
        break;
      }

      final byte = _data[_at++];
      value |= (byte & 0x7f) << 7 * i;
      if (byte < 0x80) {
        return value;
      }
    }
    throw const FormatException('Number without an end');
  }

  Uint8List bytes(int length) {
    if (length < 0 || length > _data.length - _at) {
      throw const FormatException('Message cut off');
    }

    return Uint8List.sublistView(_data, _at, _at += length);
  }

  Null skip(int length) {
    bytes(length);
  }
}
