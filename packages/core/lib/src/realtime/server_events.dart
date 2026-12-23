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

const _firstServerError = 500;

/// Whether the server takes ordinary requests, whatever it answers.
Future<bool> isServerReady(JellyfinClient client, Logger logger) async {
  try {
    await client.user.getCurrentUser();
    return true;
  } on RequestRejected catch (error) {
    return error.statusCode < _firstServerError;
  } on Exception catch (error) {
    logger.debug('The server is not ready: $error');
    return false;
  }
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

  /// Becomes true on every new line, when the server has forgotten what it was told on the last one,
  /// and only once it takes ordinary requests too.
  final isConnected = Observable(false);

  /// Counts the lines after the first. Whatever happened between two of them went unsaid.
  final gaps = Observable(0);
  bool _wasConnected = false;

  /// Each line has a number. Work that finds its number is old gives up.
  int _line = 0;
  bool _isWanted = false;
  int _failures = 0;
  ApiSocket? _socket;
  Timer? _keepAlive;
  Timer? _silence;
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
    var line = ++_line;
    try {
      // For as long as the line is open, so that it follows the server to another address at once.
      await _client.route.reach(isLasting: true, () {
        if (line != _line) {
          return Future.value();
        }

        unawaited(_hangUp());
        return _talk(line = ++_line);
      });
    } on RequestRejected catch (error) {
      _logger.debug('Event line refused: $error');
      // This looks the same for a sign-in that ended as for a server in trouble. An ordinary
      // request tells which, and signs out when it is the first.
      await isServerReady(_client, _logger);
    } on Exception catch (error) {
      _logger.debug('Event line failed: $error');
    }
    if (line == _line) {
      _callAgain();
    }
  }

  Future<void> _talk(int line) async {
    final socket = await _connector.connect(_client.resolve('/socket'), {'Authorization': _client.authorization});
    if (line != _line) {
      return socket.close();
    }

    _socket = socket;
    _signalEvery(keepAliveInterval);
    unawaited(_waitUntilReady(line));
    await socket.messages.forEach((message) => line == _line ? _receive(message) : null);
  }

  void _receive(Object? message) {
    // Any message is proof of life, and only a line that works starts the delays over.
    _silence?.cancel();
    _failures = 0;
    if (message case {'MessageType': final String type}) {
      if (type == SessionMessageType.forceKeepAlive.value) {
        _onAskedForLife(message['Data']);
      }
      _events.add(ServerEvent(SessionMessageType(type), message['Data']));
    }
  }

  /// The server says how many seconds of silence it takes before it hangs up.
  void _onAskedForLife(Object? limit) {
    _signalEvery(limit is int && limit > 1 ? Duration(seconds: limit) ~/ 2 : keepAliveInterval);
    _signal();
  }

  void _signalEvery(Duration interval) {
    _keepAlive?.cancel();
    _keepAlive = Timer.periodic(interval, (_) => _signal());
  }

  /// The server answers each of these. A line that lost its network says nothing, not even that it ended.
  void _signal() {
    send(SessionMessageType.keepAlive);
    _silence?.cancel();
    _silence = Timer(silenceLimit, () {
      _logger.debug('Event line went silent');
      _callAgain();
    });
  }

  /// A server that has just started opens the line some seconds before it can do anything else.
  Future<void> _waitUntilReady(int line) async {
    while (line == _line) {
      if (await isServerReady(_client, _logger)) {
        return line == _line ? _onReady() : null;
      }

      await Future<void>.delayed(readyCheckInterval);
    }
  }

  void _onReady() {
    isConnected.value = true;
    if (_wasConnected) {
      gaps.value++;
    }
    _wasConnected = true;
  }

  void _callAgain() {
    _line++;
    unawaited(_hangUp());
    _retry?.cancel();
    _retry = Timer(reconnectDelays[_failures.clamp(0, reconnectDelays.length - 1)], () => unawaited(_connect()));
    _failures++;
  }

  Future<void> _hangUp() async {
    final socket = _socket;
    _socket = null;
    _keepAlive?.cancel();
    _silence?.cancel();
    isConnected.value = false;
    await socket?.close();
  }
}
