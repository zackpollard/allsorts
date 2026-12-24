import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';

import 'lan_discovery.dart';

/// Asks each address of the home network by itself for a Jellyfin server, on a device where no app may ask all of them
/// at once. It does so gently, a few at a time, and stops as soon as nobody listens.
class NeighbourSearch implements ServerDiscovery {
  const NeighbourSearch({
    Future<List<InternetAddress>> Function() findOwn = findOwnAddresses,
    required Future<bool> Function(InternetAddress neighbour) isRefused,
    required Future<void> Function() openSettings,
    Future<RawDatagramSocket> Function() bind = LanDiscovery.bind,
    int port = LanDiscovery.port,
    Duration patience = const Duration(milliseconds: 500),
  }) : _findOwn = findOwn,
       _isRefused = isRefused,
       _openSettings = openSettings,
       _bind = bind,
       _port = port,
       _patience = patience;

  /// A question gets lost now and then.
  static const _attempts = 2;
  static const _atOnce = 48;

  final Future<List<InternetAddress>> Function() _findOwn;

  /// Whether the device keeps this app from its neighbours. Only looked at when no question went out.
  final Future<bool> Function(InternetAddress neighbour) _isRefused;

  /// See [SearchRefused.openSettings].
  final Future<void> Function() _openSettings;
  final Future<RawDatagramSocket> Function() _bind;
  final int _port;

  /// How long each has to answer.
  final Duration _patience;

  /// The addresses that this device has at home, over Wi-Fi or a cable. The network of a phone company and a tunnel to
  /// elsewhere are no home.
  static Future<List<InternetAddress>> findOwnAddresses() async {
    try {
      return [
        for (final network in await NetworkInterface.list(type: InternetAddressType.IPv4))
          if (network.name.startsWith('en')) ...network.addresses.where(isAtHome),
      ];
    } on SocketException {
      return const [];
    }
  }

  /// Whether it is one of those that routers hand out.
  static bool isAtHome(InternetAddress address) => switch (address.rawAddress) {
    [10, ...] || [192, 168, ...] => true,
    [172, final second, ...] => second >= 16 && second < 32,
    _ => false,
  };

  /// All that differ from it in the last number only. In most homes that is everybody, and in a larger network a part.
  static Iterable<InternetAddress> _listNeighbours(InternetAddress own) {
    final network = own.rawAddress.take(3).join('.');
    return [for (var last = 1; last < 255; last++) InternetAddress('$network.$last')];
  }

  @override
  Stream<DiscoveredServer> search() async* {
    final seen = <String>{};
    for (var attempt = 0; attempt < _attempts; attempt++) {
      final neighbours = {for (final own in await _findOwn()) ..._listNeighbours(own)};
      for (var first = 0; first < neighbours.length; first += _atOnce) {
        final answers = await Future.wait(neighbours.skip(first).take(_atOnce).map(_ask));
        // Also ends the search here when nobody listens any more.
        yield* Stream.fromIterable([
          for (final (:server, wasAsked: _) in answers)
            if (server != null && seen.add(server.id)) server,
        ]);
        if (answers.any((answer) => answer.wasAsked)) {
          continue;
        }

        if (await _isRefused(neighbours.first)) {
          throw SearchRefused(openSettings: _openSettings);
        }

        // There is no network any more, or its owner is being asked whether this app may use it. That turns the first
        // question down.
        await Future<void>.delayed(_patience);
        break;
      }
    }
  }

  /// With a socket for each, because one address that cannot be reached would end it for the others.
  Future<({bool wasAsked, DiscoveredServer? server})> _ask(InternetAddress address) async {
    RawDatagramSocket? socket;
    Timer? limit;
    try {
      socket = await _bind();
      limit = Timer(_patience, socket.close);
      socket.send(LanDiscovery.question, address, _port);
      await for (final event in socket) {
        final answer = event == RawSocketEvent.read ? socket.receive() : null;
        if (answer != null) {
          return (wasAsked: true, server: LanDiscovery.parseAnswer(answer.data));
        }
      }
      return (wasAsked: true, server: null);
    } on SocketException {
      return (wasAsked: false, server: null);
    } finally {
      limit?.cancel();
      socket?.close();
    }
  }
}
