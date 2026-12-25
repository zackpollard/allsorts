import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/platform/shared/lan_discovery.dart';
import 'package:client/platform/windows/windows_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

const _home = '192.168.1.7';
const _vpn = '10.8.0.2';

/// The networks of a computer that exist only here, by its own address in each, with the IDs of the servers there.
class _Networks {
  _Networks(this.servers);

  final Map<String, List<String>> servers;

  /// Those that went after the computer had said that it is in them.
  final gone = <String>{};

  /// From where everybody was asked.
  final asked = <String>[];
  final sockets = <_Socket>[];

  Future<List<InternetAddress>> findOwn() async => [for (final own in servers.keys) InternetAddress(own)];

  Future<RawDatagramSocket> bind(InternetAddress own) async {
    if (gone.contains(own.address)) {
      throw const SocketException('The requested address is not valid in its context');
    }

    final socket = _Socket(this, own.address);
    sockets.add(socket);
    return socket;
  }

  Iterable<_Socket> get openSockets => sockets.where((socket) => socket.isOpen);
}

class _Socket extends Stream<RawSocketEvent> implements RawDatagramSocket {
  _Socket(this._networks, this._own);

  final _Networks _networks;
  final String _own;
  final _events = StreamController<RawSocketEvent>();
  final _answers = <Datagram>[];
  bool isOpen = true;

  @override
  int send(List<int> question, InternetAddress address, int port) {
    expectSync((question, address.address, port), (LanDiscovery.question, '255.255.255.255', LanDiscovery.port));
    _networks.asked.add(_own);
    // As Windows does it: from any address, it goes out through the first card only.
    final way = _own == InternetAddress.anyIPv4.address ? _networks.servers.keys.firstOrNull : _own;
    for (final id in _networks.servers[way] ?? const <String>[]) {
      final answer = jsonEncode({'Address': 'http://$id:8096', 'Id': id, 'Name': id});
      _answers.add(Datagram(utf8.encode(answer), InternetAddress('10.0.0.1'), port));
      _events.add(RawSocketEvent.read);
    }
    return question.length;
  }

  @override
  Datagram? receive() => _answers.isEmpty ? null : _answers.removeAt(0);

  @override
  void close() {
    isOpen = false;
    unawaited(_events.close());
  }

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _events.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  /// Looks around for as long as that takes, and says which servers came.
  Future<List<String>> look(WidgetTester tester, _Networks networks) async {
    final found = <String>[];
    var isOver = false;
    final sut = WindowsDiscovery(findOwn: networks.findOwn, bind: networks.bind);
    sut.search().listen((server) => found.add(server.id), onDone: () => isOver = true);
    for (var second = 0; second < 6; second++) {
      expect(isOver, isFalse);
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
    expect(isOver, isTrue);
    return found;
  }

  testWidgets('finds servers in every network, whichever card Windows likes best', (tester) async {
    final networks = _Networks({
      _vpn: ['work'],
      _home: ['home'],
    });

    expect(await look(tester, networks), unorderedEquals(['work', 'home']));
    expect(networks.openSockets, isEmpty);
  });

  testWidgets('names a server once that is in two of them, and asks three times in each', (tester) async {
    final networks = _Networks({
      _vpn: ['home'],
      _home: ['home'],
    });

    expect(await look(tester, networks), ['home']);
    expect(networks.asked, unorderedEquals([_vpn, _vpn, _vpn, _home, _home, _home]));
  });

  testWidgets('goes on in the others when a network has just gone', (tester) async {
    final networks = _Networks({
      _vpn: [],
      _home: ['home'],
    })..gone.add(_vpn);

    expect(await look(tester, networks), ['home']);
  });

  testWidgets('asks all the same where the computer says that it is in none', (tester) async {
    final networks = _Networks({});

    await look(tester, networks);

    expect(networks.asked.toSet(), {InternetAddress.anyIPv4.address});
  });
}
