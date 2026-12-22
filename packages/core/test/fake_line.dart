import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fakes.dart';

/// The line to the server, which tests open, drop and talk through.
class FakeLine implements ApiSocketConnector {
  final sent = <Object>[];
  late ServerEvents _events;
  StreamController<Object?> _incoming = StreamController(sync: true);

  ServerEvents events(JellyfinClient client) =>
      _events = ServerEvents(client: client, connector: this, logger: MemoryLogger());

  void open() => _events.open();

  void drop() => unawaited(_events.close());

  void emit(SessionMessageType type, [Object? data]) => _incoming.add({'MessageType': type.value, 'Data': data});

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    _incoming = StreamController(sync: true);
    return _FakeSocket(_incoming, sent);
  }
}

class _FakeSocket implements ApiSocket {
  _FakeSocket(this._incoming, this._sent);

  final StreamController<Object?> _incoming;
  final List<Object> _sent;

  @override
  Stream<Object?> get messages => _incoming.stream;

  /// Answers signs of life, as the server does.
  @override
  void send(Object message) {
    _sent.add(message);
    if (message case {'MessageType': 'KeepAlive'}) {
      scheduleMicrotask(() => _incoming.isClosed ? null : _incoming.add({'MessageType': 'KeepAlive'}));
    }
  }

  @override
  Future<void> close() async => unawaited(_incoming.close());
}
