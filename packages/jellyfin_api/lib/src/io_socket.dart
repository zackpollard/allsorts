import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'client.dart';

const _connectTimeout = Duration(seconds: 10);

/// Opens the server's event socket.
class IoSocketConnector implements ApiSocketConnector {
  const IoSocketConnector();

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    try {
      final address = uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws');
      return _IoSocket(await WebSocket.connect('$address', headers: headers).timeout(_connectTimeout));
    } on TimeoutException {
      throw const ServerUnreachable('No answer in time');
    } on IOException catch (error) {
      throw ServerUnreachable('$error');
    }
  }
}

class _IoSocket implements ApiSocket {
  _IoSocket(this._socket);

  final WebSocket _socket;

  @override
  late final Stream<Object?> messages = _socket.where((message) => message is String).map(_decode);

  @override
  void send(Object message) => _socket.add(jsonEncode(message));

  @override
  Future<void> close() => _socket.close();

  static Object? _decode(Object? message) {
    try {
      return jsonDecode(message! as String);
    } on FormatException {
      return null;
    }
  }
}
