@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:client/platform/shared/lan_discovery.dart';
import 'package:client/platform/shared/neighbour_search.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

/// Someone in a network that is only pretended: this PC has all addresses that begin with 127.
class _Neighbour {
  _Neighbour._(this._socket, String id, this._silences) {
    _socket.listen((event) {
      final question = event == RawSocketEvent.read ? _socket.receive() : null;
      if (question == null) {
        return;
      }

      asked.add(utf8.decode(question.data));
      if (asked.length > _silences) {
        final answer = {'Address': 'http://${_socket.address.address}:8096', 'Id': id, 'Name': id};
        _socket.send(utf8.encode(jsonEncode(answer)), question.address, question.port);
      }
    });
  }

  static Future<_Neighbour> moveIn(int last, {required int port, String id = 'home', int silences = 0}) async {
    final socket = await RawDatagramSocket.bind('127.0.77.$last', port);
    addTearDown(socket.close);
    return _Neighbour._(socket, id, silences);
  }

  final RawDatagramSocket _socket;

  /// How many questions get lost on the way.
  final int _silences;
  final asked = <String>[];
}

void main() {
  late int port;
  late List<InternetAddress> own;
  late List<InternetAddress> looks;
  late bool isRefused;

  setUp(() async {
    final free = await RawDatagramSocket.bind('127.0.77.254', 0);
    port = free.port;
    free.close();
    own = [InternetAddress('127.0.77.9')];
    looks = [];
    isRefused = false;
  });

  NeighbourSearch newSearch({Future<RawDatagramSocket> Function() bind = LanDiscovery.bind}) => NeighbourSearch(
    findOwn: () async => own,
    isRefused: (neighbour) async {
      looks.add(neighbour);
      return isRefused;
    },
    openSettings: () async {},
    bind: bind,
    port: port,
    patience: const Duration(milliseconds: 100),
  );

  test('finds everyone at home, wherever they live', () async {
    final first = await _Neighbour.moveIn(1, port: port, id: 'first');
    await _Neighbour.moveIn(254, port: port, id: 'last');

    final found = await newSearch().search().toList();

    expect(
      found.map((server) => (server.id, server.address)),
      unorderedEquals([('first', 'http://127.0.77.1:8096'), ('last', 'http://127.0.77.254:8096')]),
    );
    expect(first.asked, everyElement(utf8.decode(LanDiscovery.question)));
    expect(looks, isEmpty);
  });

  test('asks a second time, because questions get lost', () async {
    final server = await _Neighbour.moveIn(20, port: port, silences: 1);

    final found = await newSearch().search().toList();

    expect((found.length, server.asked.length), (1, 2));
  });

  test('stops when nobody listens any more', () async {
    await _Neighbour.moveIn(1, port: port);
    final last = await _Neighbour.moveIn(254, port: port);

    await newSearch().search().first;
    final asked = last.asked.length;
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(last.asked.length, asked);
  });

  test('stops as well before anybody was found', () async {
    final last = await _Neighbour.moveIn(254, port: port);

    final search = newSearch().search().listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await search.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 800));

    expect(last.asked, isEmpty);
  });

  test('asks nobody without a network at home', () async {
    own = [];

    expect(await newSearch().search().toList(), isEmpty);
    expect(looks, isEmpty);
  });

  group('where no question goes out', () {
    // Nothing leaves this PC from an address that leads back to it, and the system says so for each.
    late NeighbourSearch sut;
    setUp(() {
      own = [InternetAddress('198.51.100.9')];
      sut = newSearch(bind: () => RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0));
    });

    test('says so when whoever owns the device wants it that way', () async {
      isRefused = true;

      await expectLater(sut.search(), emitsError(isA<SearchRefused>()));

      expect(looks.map((address) => address.address), ['198.51.100.1']);
    });

    test('tries once more, as the device may still be asking', () async {
      expect(await sut.search().toList(), isEmpty);

      expect(looks, hasLength(2));
    });
  });

  for (final (address, isAtHome) in [
    ('10.1.2.3', true),
    ('192.168.0.7', true),
    ('172.16.0.1', true),
    ('172.32.0.1', false),
    ('100.64.0.1', false),
    ('169.254.3.4', false),
    ('127.0.0.1', false),
    ('8.8.8.8', false),
  ]) {
    test('$address is ${isAtHome ? '' : 'not '}one that routers hand out', () {
      expect(NeighbourSearch.isAtHome(InternetAddress(address)), isAtHome);
    });
  }
}
