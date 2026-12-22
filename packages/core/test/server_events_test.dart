import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';

class _Socket implements ApiSocket {
  final incoming = StreamController<Object?>();
  final sent = <Object>[];
  bool isClosed = false;
  Completer<void>? holdClose;

  @override
  Stream<Object?> get messages => incoming.stream;

  @override
  void send(Object message) => sent.add(message);

  @override
  Future<void> close() async {
    isClosed = true;
    unawaited(incoming.close());
    await holdClose?.future;
  }
}

class _Connector implements ApiSocketConnector {
  final sockets = <_Socket>[];
  final attempts = <(Uri, Map<String, String>)>[];
  Completer<void>? hold;
  bool isReachable = true;

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    attempts.add((uri, headers));
    await hold?.future;
    if (!isReachable) {
      throw const ServerUnreachable('');
    }

    sockets.add(_Socket());
    return sockets.last;
  }
}

void main() {
  (ServerEvents, _Connector) newSut() {
    final connector = _Connector();
    final sut = ServerEvents(client: FakeServer().client(), connector: connector, logger: MemoryLogger());
    addTearDown(sut.close);
    return (sut, connector);
  }

  test('signs in with the header, so that no token ends up in a log', () async {
    final (sut, connector) = newSut();

    sut.open();
    await pumpEventQueue();

    final (uri, headers) = connector.attempts.single;
    expect('$uri', 'http://server/socket');
    expect(headers['Authorization'], contains('Token="token"'));
    expect(sut.isConnected.value, isTrue);
  });

  test('passes on events by type and ignores nonsense', () async {
    final (sut, connector) = newSut();
    final seen = <Map<String, Object?>>[];
    sut.on(SessionMessageType.timerCreated).listen((event) => seen.add(event.fields));
    sut.open();
    await pumpEventQueue();

    connector.sockets.single.incoming
      ..add(null)
      ..add({'MessageType': 'ForceKeepAlive', 'Data': 60})
      ..add({
        'MessageType': 'TimerCreated',
        'Data': {'Id': 't1'},
      });
    await pumpEventQueue();

    expect(seen, [
      {'Id': 't1'},
    ]);
  });

  test('calls again when the line drops', () async {
    final (sut, connector) = newSut();
    final states = <bool>[];
    sut.isConnected.listen(states.add);
    sut.open();
    await pumpEventQueue();

    await connector.sockets.single.incoming.close();
    await Future<void>.delayed(reconnectDelays.first + const Duration(milliseconds: 100));

    expect(connector.sockets, hasLength(2));
    expect(states, [true, false, true]);
  });

  test('does not call again when it is closed while hanging up', () async {
    final (sut, connector) = newSut();
    sut.open();
    await pumpEventQueue();
    final holdClose = connector.sockets.single.holdClose = Completer();
    await connector.sockets.single.incoming.close();
    await pumpEventQueue();

    unawaited(sut.close());
    holdClose.complete();
    await Future<void>.delayed(reconnectDelays.first + const Duration(milliseconds: 100));

    expect(connector.attempts, hasLength(1));
  });

  test('does not open a line that was given up while connecting', () async {
    final (sut, connector) = newSut();
    connector.hold = Completer();
    sut.open();

    await sut.close();
    connector.hold!.complete();
    await pumpEventQueue();

    expect(connector.sockets.single.isClosed, isTrue);
    expect(sut.isConnected.value, isFalse);
  });

  test('has one line however often it is opened', () async {
    final (sut, connector) = newSut();

    sut
      ..open()
      ..open();
    await pumpEventQueue();
    sut.open();
    await pumpEventQueue();

    expect(connector.attempts, hasLength(1));
  });
}
