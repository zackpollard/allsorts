import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../shared/neighbour_search.dart';

/// Four times what most homes have, and about as many as a search gets through. Of a larger network this is a part.
const _mostInNetwork = 1024;

/// A network card with this flag asks nobody where they are, because there is nobody but the other end (`IFF_NOARP`).
const _hasNoNeighbours = 0x80;

/// Everyone who may live in the networks at home of this computer, the nearest addresses first. The first is its own,
/// as a server may run here too.
///
/// A computer is often in other networks as well. Those of Docker and of virtual machines lead nowhere else, and in a
/// tunnel or with a phone company nobody has neighbours.
Future<List<InternetAddress>> findNeighbours({
  Future<List<NetworkInterface>> Function() listCards = _listCards,
  String routes = '/proc/net/route',
  String cards = '/sys/class/net',
}) async {
  try {
    final leadingOut = _readLeadingOut(await File(routes).readAsLines());
    return [
      ...{
        for (final card in await listCards())
          if (leadingOut.contains(card.name) && await _hasNeighbours('$cards/${card.name}/flags'))
            for (final own in card.addresses)
              if (NeighbourSearch.isAtHome(own)) ..._listNearest(own),
      }.map(_toAddress),
    ];
  } on IOException {
    // No network, or one that has gone just now.
    return const [];
  }
}

Future<List<NetworkInterface>> _listCards() => NetworkInterface.list(type: InternetAddressType.IPv4);

/// The cards that have a way to everywhere else. In the list of the kernel that is a network without any numbers.
Set<String> _readLeadingOut(List<String> routes) => {
  for (final [card, network, _, _, _, _, _, mask, ...] in routes.map((route) => route.split('\t')))
    if (int.tryParse(network, radix: 16) == 0 && int.tryParse(mask, radix: 16) == 0) card,
};

Future<bool> _hasNeighbours(String flags) async => int.parse(await File(flags).readAsString()) & _hasNoNeighbours == 0;

/// Without the first and the last address of the network, which belong to nobody.
Iterable<int> _listNearest(InterfaceAddress own) {
  final number = ByteData.sublistView(own.rawAddress).getUint32(0);
  final last = (1 << (32 - own.prefixLength)) - 1;
  return [
    for (var distance = 0; distance < min(last + 1, _mostInNetwork); distance++) number ^ distance,
  ].where((address) => address & last != 0 && address & last != last);
}

InternetAddress _toAddress(int number) =>
    InternetAddress.fromRawAddress(Uint8List.sublistView(ByteData(4)..setUint32(0, number)));
