import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../observable.dart';
import '../ports.dart';

class ServerEvent {
  const ServerEvent(this.type, this.data);

  final SessionMessageType type;

  /// Decoded JSON. Its shape depends on the type.
  final Object? data;

  /// For the many types that carry an object.
  Map<String, Object?> get fields => switch (data) {
    final Map<String, Object?> fields => fields,
    _ => const {},
  };
}

/// Keeps a line open to the server for as long as it is wanted, and calls again when it drops.
class ServerEvents {
  ServerEvents({required JellyfinClient client, required ApiSocketConnector connector, required Logger logger})
    : _client = client,
      _connector = connector,
      _logger = logger;

  final JellyfinClient _client;
  final ApiSocketConnector _connector;
  final Logger _logger;
  final _events = StreamController<ServerEvent>.broadcast();

  /// Becomes true on every new line, when the server has forgotten what it was told on the last one.
  final isConnected = Observable(false);

  /// Each line has a number. Work that finds its number is old gives up.
  int _line = 0;
  bool _isWanted = false;
  int _failures = 0;
  ApiSocket? _socket;
  Timer? _keepAlive;
  Timer? _retry;

  Stream<ServerEvent> get all => _events.stream;

  Stream<ServerEvent> on(SessionMessageType type) => all.where((event) => event.type == type);

  void open() {
    if (!_isWanted) {
      _isWanted = true;
      _failures = 0;
      unawaited(_connect());
    }
  }

  Future<void> close() async {
    _isWanted = false;
    _line++;
    _retry?.cancel();
    await _hangUp();
  }

  /// Ignored while there is no line.
  void send(SessionMessageType type, [Object? data]) => _socket?.send({'MessageType': type.value, 'Data': ?data});

  Future<void> _connect() async {
    final line = ++_line;
    try {
      final socket = await _connector.connect(_client.resolve('/socket'), {'Authorization': _client.authorization});
      if (line != _line) {
        return await socket.close();
      }

      _socket = socket;
      _failures = 0;
      _keepAlive = Timer.periodic(keepAliveInterval, (_) => send(SessionMessageType.keepAlive));
      isConnected.value = true;
      await socket.messages.forEach((message) => line == _line ? _receive(message) : null);
    } on Exception catch (error) {
      _logger.debug('Event line failed: $error');
    }
    if (line != _line) {
      return;
    }

    await _hangUp();
    if (line == _line) {
      _retry = Timer(reconnectDelays[_failures.clamp(0, reconnectDelays.length - 1)], () => unawaited(_connect()));
      _failures++;
    }
  }

  void _receive(Object? message) {
    if (message case {'MessageType': final String type}) {
      _events.add(ServerEvent(SessionMessageType(type), message['Data']));
    }
  }

  Future<void> _hangUp() async {
    final socket = _socket;
    _socket = null;
    _keepAlive?.cancel();
    isConnected.value = false;
    await socket?.close();
  }
}
