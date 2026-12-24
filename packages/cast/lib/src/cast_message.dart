import 'dart:convert';
import 'dart:typed_data';

import 'constants.dart';
import 'wire.dart';

typedef Json = Map<String, Object?>;

/// One message on the line. All of them have text in them, except those about the proof.
class CastMessage {
  CastMessage({required this.source, required this.target, required this.namespace, required String this.text})
    : bytes = null;

  CastMessage.words({required this.source, required this.target, required this.namespace, required Json words})
    : text = jsonEncode(words),
      bytes = null;

  CastMessage.bytes({
    required this.source,
    required this.target,
    required this.namespace,
    required Uint8List this.bytes,
  }) : text = null;

  /// Without the length in front. Throws a [FormatException] when it is damaged.
  factory CastMessage.read(Uint8List data) {
    final fields = WireFields(data);
    final (source, target, namespace) = (fields.text(_source), fields.text(_target), fields.text(_namespace));
    final (text, bytes) = (fields.text(_text), fields.bytes(_binary));
    if (source == null || target == null || namespace == null || (text ?? bytes) == null) {
      throw const FormatException('Message without what every one has');
    }

    return text != null
        ? CastMessage(source: source, target: target, namespace: namespace, text: text)
        : CastMessage.bytes(source: source, target: target, namespace: namespace, bytes: bytes!);
  }

  static const _version = 1, _source = 2, _target = 3, _namespace = 4, _kind = 5, _text = 6, _binary = 7;

  final String source;
  final String target;
  final String namespace;
  final String? text;
  final Uint8List? bytes;

  /// Null when there is something else in it. What pages say to each other is up to them.
  late final Json? words = _readWords();

  /// With the length in front, as it goes over the line.
  Uint8List write() {
    final fields = WireWriter()
      ..number(_version, 0)
      ..text(_source, source)
      ..text(_target, target)
      ..text(_namespace, namespace)
      ..number(_kind, bytes == null ? 0 : 1);
    if (bytes case final Uint8List bytes) {
      fields.bytes(_binary, bytes);
    } else {
      fields.text(_text, text!);
    }
    final body = fields.take();
    if (body.length > longestMessage) {
      throw ArgumentError.value(body.length, 'length', 'Message too long');
    }

    return Uint8List(lengthBytes + body.length)
      ..buffer.asByteData().setUint32(0, body.length)
      ..setAll(lengthBytes, body);
  }

  Json? _readWords() {
    try {
      final Object? words = jsonDecode(text ?? '');
      return words is Json ? words : null;
    } on FormatException {
      return null;
    }
  }
}

const lengthBytes = 4;

/// Puts messages together again, wherever the line cut them.
class MessageReader {
  final _held = BytesBuilder();
  int _needed = lengthBytes;

  /// The messages that are whole now. Throws a [FormatException] when one is damaged, and nothing can be read after it.
  List<CastMessage> add(Uint8List data) {
    _held.add(data);
    if (_held.length < _needed) {
      return const [];
    }

    final messages = <CastMessage>[];
    var rest = _held.takeBytes();
    _needed = lengthBytes;
    while (rest.length >= lengthBytes) {
      final length = ByteData.sublistView(rest).getUint32(0);
      if (length > longestMessage) {
        throw FormatException('Message too long', length);
      }

      final end = lengthBytes + length;
      if (rest.length < end) {
        _needed = end;
        break;
      }

      messages.add(CastMessage.read(Uint8List.sublistView(rest, lengthBytes, end)));
      rest = Uint8List.sublistView(rest, end);
    }
    _held.add(rest);
    return messages;
  }
}
