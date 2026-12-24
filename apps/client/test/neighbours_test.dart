@TestOn('!windows')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/linux/neighbours.dart';
import 'package:flutter_test/flutter_test.dart';

class _Own implements InterfaceAddress {
  _Own(String address, this.prefixLength) : _address = InternetAddress(address);

  final InternetAddress _address;

  @override
  final int prefixLength;

  @override
  Uint8List get rawAddress => _address.rawAddress;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Card implements NetworkInterface {
  _Card(this.name, this.index, this.addresses);

  @override
  final String name;

  @override
  final int index;

  @override
  final List<InterfaceAddress> addresses;
}

void main() {
  const usual = '0x1003', tunnel = '0x1091';

  late Directory system;
  late List<NetworkInterface> cards;
  late List<String> routes;

  setUp(() {
    system = Directory.systemTemp.createTempSync('neighbours');
    cards = [];
    routes = ['Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\t\tMTU\tWindow\tIRTT'];
  });
  tearDown(() => system.deleteSync(recursive: true));

  /// Puts a card in, with its own [address] and how many bits of that name the network.
  void plugIn(String card, String address, int prefix, {String flags = usual}) {
    cards.add(_Card(card, cards.length + 2, [_Own(address, prefix)]));
    routes.add('$card\t0001A8C0\t00000000\t0001\t0\t0\t100\t00FFFFFF\t0\t0\t0      ');
    File('${system.path}/$card/flags')
      ..createSync(recursive: true)
      ..writeAsStringSync('$flags\n');
  }

  void leadOut(String card) => routes.add('$card\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0      ');

  Future<List<Neighbour>> findWithCards() {
    final file = File('${system.path}/route')..writeAsStringSync('${routes.join('\n')}\n');
    return findNeighbours(listCards: () async => cards, routes: file.path, cards: system.path);
  }

  Future<List<String>> find() async => [for (final (:address, card: _) in await findWithCards()) address.address];

  for (final card in ['enp5s0', 'eth0', 'wlp3s0', 'wlan0', 'br0']) {
    test('lists everyone at home over $card, the nearest first', () async {
      leadOut(card);
      plugIn(card, '192.168.1.7', 24);

      final neighbours = await find();

      expect(neighbours, unorderedEquals([for (var last = 1; last < 255; last++) '192.168.1.$last']));
      expect(neighbours.take(3), ['192.168.1.7', '192.168.1.6', '192.168.1.5']);
    });
  }

  test('lists nobody in networks that are no home', () async {
    leadOut('tun0');
    leadOut('wwan0');
    leadOut('eno1');
    // How some tunnels take over without a new way to everywhere else.
    routes.add('tap0\t00000000\t0100090A\t0003\t0\t0\t0\t00000080\t0\t0\t0      ');
    plugIn('docker0', '172.17.0.1', 16);
    plugIn('virbr0', '192.168.122.1', 24);
    plugIn('tun0', '10.8.0.6', 24, flags: tunnel);
    plugIn('tap0', '10.9.0.6', 24);
    plugIn('tailscale0', '100.101.102.103', 32, flags: tunnel);
    plugIn('wwan0', '100.64.0.9', 24);
    plugIn('eno1', '203.0.113.9', 24);

    expect(await find(), isEmpty);
  });

  test('lists all of a larger network', () async {
    leadOut('wlan0');
    plugIn('wlan0', '192.168.5.20', 22);

    final neighbours = await find();

    expect(neighbours, hasLength(1022));
    expect(neighbours.take(256), everyElement(startsWith('192.168.5.')));
    expect(neighbours, containsAll(['192.168.4.1', '192.168.5.0', '192.168.6.255', '192.168.7.254']));
    expect(neighbours, isNot(anyOf(contains('192.168.4.0'), contains('192.168.7.255'))));
  });

  test('lists the nearest thousand of a huge one', () async {
    leadOut('eth0');
    plugIn('eth0', '10.0.5.20', 8);

    final neighbours = await find();

    expect(neighbours, hasLength(1024));
    expect(neighbours.toSet().map((address) => address.split('.')[2]).toSet(), {'4', '5', '6', '7'});
  });

  test('lists those once whom two cards lead to, with the card that is the better way', () async {
    plugIn('wlp3s0', '192.168.1.8', 24);
    plugIn('enp5s0', '192.168.1.7', 24);
    ['enp5s0', 'wlp3s0'].forEach(leadOut);

    final neighbours = await findWithCards();

    expect(neighbours, hasLength(254));
    expect(neighbours.map((neighbour) => neighbour.card).toSet(), {3});
  });

  test('knows which card leads to whom', () async {
    for (final (card, address) in [('enp5s0', '192.168.1.7'), ('wlp3s0', '192.168.2.7')]) {
      leadOut(card);
      plugIn(card, address, 24);
    }

    expect([
      for (final (:address, :card) in await findWithCards()) (address.address, card),
    ], containsAll([('192.168.1.7', 2), ('192.168.1.254', 2), ('192.168.2.7', 3), ('192.168.2.254', 3)]));
  });

  test('lists nobody without a network, or where the system does not tell', () async {
    expect(await find(), isEmpty);
    expect(await findNeighbours(listCards: () async => cards, routes: '${system.path}/none'), isEmpty);

    leadOut('eth0');
    plugIn('eth0', '192.168.1.7', 24);
    File('${system.path}/eth0/flags').deleteSync();
    expect(await find(), isEmpty);
  });

  test('can read what a real system writes', () => expect(findNeighbours(), completes), testOn: 'linux');

  test('names a card in the way that a real system understands', () async {
    final cards = await NetworkInterface.list(includeLoopback: true);
    final itself = cards.firstWhere((card) => card.addresses.any((address) => address.isLoopback));
    final socket = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(socket.close);

    expect(() => socket.setRawOption(throughCard(itself.index)), returnsNormally);
    expect(() => socket.setRawOption(throughCard(0x7fffffff)), throwsA(isA<OSError>()));
  }, testOn: 'linux');
}
