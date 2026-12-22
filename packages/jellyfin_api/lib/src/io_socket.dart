import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'client.dart';

const _connectTimeout = Duration(seconds: 10);

/// Opens the server's event socket.
class IoSocketConnector implements ApiSocketConnector {
  const IoSocketConnector({Duration timeout = _connectTimeout}) : _timeout = timeout;

  final Duration _timeout;

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    final address = uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws');
    final opening = WebSocket.connect('$address', headers: headers);
    try {
      return _IoSocket(await opening.timeout(_timeout));
    } on TimeoutException {
      // It may still open later, when nobody is waiting for it any more.
      unawaited(opening.then<void>((socket) => socket.close(), onError: (_) {}));
      throw const ServerUnreachable('No answer in time');
    } on WebSocketException catch (error) {
      final status = error.httpStatusCode;
      throw status == HttpStatus.unauthorized || status == HttpStatus.forbidden
          ? RequestRejected(status!, uri.path)
          : ServerUnreachable('$error');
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
