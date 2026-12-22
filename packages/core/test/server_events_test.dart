import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_time.dart';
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
  Exception? failure;

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    attempts.add((uri, headers));
    await hold?.future;
    if (failure case final Exception failure) {
      throw failure;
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

  test('counts as connected once a server that is starting takes requests', () async {
    final time = FakeTime();
    await time.run(() async {
      final server = FakeServer({
        'GET /Users/Me': const Sequence([503, ServerUnreachable(''), <String, Object?>{}]),
      });
      final sut = ServerEvents(client: server.client(), connector: _Connector(), logger: MemoryLogger());
      addTearDown(sut.close);
      final states = <bool>[];
      sut.isConnected.listen(states.add);

      sut.open();
      await time.settle();
      expect(states, isEmpty);

      await time.pass(readyCheckInterval * 3);
      expect(states, [true]);
      expect(server.to('/Users/Me'), hasLength(3));
    });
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

  group('a line that is watched', () {
    const askForLife = {'MessageType': 'ForceKeepAlive', 'Data': 60};
    const alive = {'MessageType': 'KeepAlive'};

    test('answers the server at once, then every half of the time it allows', () async {
      final time = FakeTime();
      await time.run(() async {
        final (sut, connector) = newSut();
        sut.open();
        await time.settle();
        final socket = connector.sockets.single..incoming.add(askForLife);
        await time.settle();
        expect(socket.sent, [alive]);

        socket.incoming.add(alive);
        await time.pass(const Duration(seconds: 30));

        expect(socket.sent, [alive, alive]);
        expect(connector.sockets, hasLength(1));
      });
    });

    test('is replaced when a sign of life gets no answer', () async {
      final time = FakeTime();
      await time.run(() async {
        final (sut, connector) = newSut();
        sut.open();
        await time.settle();
        connector.sockets.single.incoming.add(askForLife);

        await time.pass(silenceLimit + reconnectDelays.first);

        expect(connector.sockets, hasLength(2));
        expect(connector.sockets.first.isClosed, isTrue);
        expect(sut.isConnected.value, isTrue);
      });
    });

    test('waits longer each time the server stays away', () async {
      final time = FakeTime();
      await time.run(() async {
        final (sut, connector) = newSut();
        connector.failure = const ServerUnreachable('');
        sut.open();

        await time.pass(const Duration(seconds: 60));

        // At 0, 1, 6, 21 and 51 seconds.
        expect(connector.attempts, hasLength(5));
      });
    });

    test('asks an ordinary question when it is refused, because that signs out if the sign-in ended', () async {
      final time = FakeTime();
      await time.run(() async {
        final server = FakeServer({'GET /Users/Me': 401});
        final connector = _Connector()..failure = const RequestRejected(403, '/socket');
        final sut = ServerEvents(client: server.client(), connector: connector, logger: MemoryLogger());
        addTearDown(sut.close);

        sut.open();
        await time.settle();

        expect(server.to('/Users/Me'), hasLength(1));
      });
    });
  });
}
