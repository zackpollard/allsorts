import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';

import '../shared/lan_discovery.dart';

/// Asks in every network that this computer is in. Left to itself, Windows sends a question to everybody through the card
/// that it likes best, and only there. That can be a VPN, or a network of virtual machines.
class WindowsDiscovery implements ServerDiscovery {
  const WindowsDiscovery({
    Future<List<InternetAddress>> Function() findOwn = findOwnAddresses,
    Future<RawDatagramSocket> Function(InternetAddress own) bind = _bindTo,
  }) : _findOwn = findOwn,
       _bind = bind;

  final Future<List<InternetAddress>> Function() _findOwn;

  /// What is sent from an address of ours goes out through the card that has it.
  final Future<RawDatagramSocket> Function(InternetAddress own) _bind;

  static Future<RawDatagramSocket> _bindTo(InternetAddress own) => RawDatagramSocket.bind(own, 0);

  static Future<List<InternetAddress>> findOwnAddresses() async {
    try {
      return [for (final card in await NetworkInterface.list(type: InternetAddressType.IPv4)) ...card.addresses];
    } on SocketException {
      return const [];
    }
  }

  @override
  Stream<DiscoveredServer> search() async* {
    final own = await _findOwn();
    // Without a network there may be one in a moment.
    final places = own.isEmpty ? [InternetAddress.anyIPv4] : own;
    final seen = <String>{};
    yield* _join([
      for (final place in places) LanDiscovery(bind: () => _bind(place)).search(),
    ]).where((server) => seen.add(server.id));
  }

  /// Whatever comes from any of [streams], until the last one is over.
  static Stream<T> _join<T>(List<Stream<T>> streams) => Stream.multi((all) {
    var left = streams.length;
    final parts = [
      for (final stream in streams)
        stream.listen(all.add, onError: all.addError, onDone: () => --left == 0 ? all.close() : null),
    ];
    all.onCancel = () {
      for (final part in parts) {
        unawaited(part.cancel());
      }
    };
  });
}
