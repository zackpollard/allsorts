import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Something that somebody says to everybody at home, about what is called [owner].
sealed class MdnsRecord {
  const MdnsRecord(this.owner, {required this.isOver});

  /// In small letters, as they make no difference in names.
  final String owner;

  /// Whether it held until now, as somebody says who leaves.
  final bool isOver;
}

/// There is a [service] of the kind [owner].
class MdnsService extends MdnsRecord {
  const MdnsService(super.owner, this.service, {required super.isOver});

  final String service;
}

/// Where the service [owner] is.
class MdnsPlace extends MdnsRecord {
  const MdnsPlace(super.owner, this.host, this.port, {required super.isOver});

  final String host;
  final int port;
}

/// What the service [owner] says about itself. Names are in small letters.
class MdnsTexts extends MdnsRecord {
  const MdnsTexts(super.owner, this.texts, {required super.isOver});

  final Map<String, String> texts;
}

/// Where the host [owner] is.
class MdnsAddress extends MdnsRecord {
  const MdnsAddress(super.owner, this.address, {required super.isOver});

  final InternetAddress address;
}

/// Multicast DNS (RFC 6762), as far as it takes to find the services of one kind (RFC 6763).
abstract final class Mdns {
  static const port = 5353;

  /// Whoever has something to say about what is at home listens here.
  static final everybody = {
    InternetAddressType.IPv4: InternetAddress('224.0.0.251'),
    InternetAddressType.IPv6: InternetAddress('ff02::fb'),
  };

  static const _pointer = 12, _text = 16, _place = 33, _address = 1, _longAddress = 28;
  static const _internet = 1;

  /// In a question, for an answer to whoever asks and nobody else.
  static const _toMe = 0x8000;

  /// Set in every answer, and in no question.
  static const _isAnswer = 0x8000;

  static const _longestLabel = 63;
  static const _longestName = 255;

  /// Within one name. That many labels are the most it can have.
  static const _mostPointers = 127;

  /// With all that belongs to it. Nobody may say more in one go.
  static const _longestAnswer = 9000;

  /// Who is a [service], such as `_http._tcp.local`? Everybody hears the answer, unless it is [toMe].
  static Uint8List ask(String service, {bool toMe = false}) {
    final out = BytesBuilder()..add([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    for (final label in service.split('.')) {
      out
        ..addByte(label.length)
        ..add(ascii.encode(label));
    }
    final kind = Uint8List(5);
    ByteData.sublistView(kind)
      ..setUint16(1, _pointer)
      ..setUint16(3, _internet | (toMe ? _toMe : 0));
    return (out..add(kind)).takeBytes();
  }

  /// What an answer holds of the kinds above. Anybody can send anything, so all else is nothing at all: questions, noise and
  /// answers that are cut off, lead in circles, or are only made to keep this program busy.
  static List<MdnsRecord> read(Uint8List data) {
    if (data.length > _longestAnswer) {
      return const [];
    }

    try {
      return _read(_Reader(data)).toList();
    } on FormatException {
      return const [];
    }
  }

  static Iterable<MdnsRecord> _read(_Reader reader) sync* {
    reader.short();
    if (reader.short() & _isAnswer == 0) {
      return;
    }

    final questions = reader.short();
    final records = reader.short() + reader.short() + reader.short();
    for (var i = 0; i < questions; i++) {
      reader
        ..name()
        ..skip(4);
    }
    for (var i = 0; i < records; i++) {
      final owner = reader.name();
      final kind = reader.short();
      reader.skip(2);
      final isOver = reader.short() | reader.short() == 0;
      final part = reader.part(reader.short());
      switch (kind) {
        case _pointer:
          yield MdnsService(owner, part.name(), isOver: isOver);
        case _place:
          part.skip(4);
          final port = part.short();
          yield MdnsPlace(owner, part.name(), port, isOver: isOver);
        case _text:
          yield MdnsTexts(owner, part.texts(), isOver: isOver);
        case _address:
          yield MdnsAddress(owner, InternetAddress.fromRawAddress(part.bytes(4)), isOver: isOver);
        case _longAddress:
          yield MdnsAddress(owner, InternetAddress.fromRawAddress(part.bytes(16)), isOver: isOver);
      }
    }
  }
}

class _Reader {
  _Reader(this._data, [this._at = 0, int? end]) : _end = end ?? _data.length;

  final Uint8List _data;
  int _at;
  final int _end;

  Uint8List bytes(int length) {
    if (length > _end - _at) {
      throw const FormatException('Cut off');
    }

    return Uint8List.sublistView(_data, _at, _at += length);
  }

  void skip(int length) => bytes(length);

  int short() {
    final [high, low] = bytes(2);
    return high << 8 | low;
  }

  /// The next [length] bytes by themselves, though names in them may go on elsewhere.
  _Reader part(int length) {
    final start = _at;
    skip(length);
    return _Reader(_data, start, _at);
  }

  /// One text after the other, each as `name=words`. Of two with one name the first counts.
  Map<String, String> texts() {
    final texts = <String, String>{};
    while (_at < _end) {
      final [name, ...words] = _decode(bytes(bytes(1).single)).split('=');
      texts.putIfAbsent(name.toLowerCase(), () => words.join('='));
    }
    return texts;
  }

  /// The end of a name may be that of another one, further up. Only further up, or it would never end.
  String name() {
    final labels = <String>[];
    var length = 0, pointers = 0;
    var reader = this;
    while (true) {
      final start = reader._at;
      final next = reader.bytes(1).single;
      if (next == 0) {
        return labels.join('.').toLowerCase();
      }

      if (next >= 0xc0) {
        final further = (next & 0x3f) << 8 | reader.bytes(1).single;
        if (further >= start || ++pointers > Mdns._mostPointers) {
          throw const FormatException('Leads nowhere');
        }

        reader = _Reader(_data, further, start);
      } else if (next > Mdns._longestLabel || (length += next + 1) > Mdns._longestName) {
        throw const FormatException('Too long');
      } else {
        labels.add(_decode(reader.bytes(next)));
      }
    }
  }

  static String _decode(List<int> data) => utf8.decode(data, allowMalformed: true);
}
