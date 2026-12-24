import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

/// Asks the local network for Jellyfin servers, using the server's own protocol.
class LanDiscovery implements ServerDiscovery {
  const LanDiscovery({
    Duration interval = const Duration(seconds: 2),
    Future<RawDatagramSocket> Function() bind = LanDiscovery.bind,
  }) : _interval = interval,
       _open = bind;

  static const port = 7359;
  static final question = utf8.encode('who is JellyfinServer?');
  static const _attempts = 3;
  final Duration _interval;
  final Future<RawDatagramSocket> Function() _open;

  static Future<RawDatagramSocket> bind() => RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);

  @override
  Stream<DiscoveredServer> search() async* {
    final seen = <String>{};
    for (var attempt = 0; attempt < _attempts; attempt++) {
      final rest = Future<void>.delayed(_interval);
      try {
        await for (final server in _ask()) {
          if (seen.add(server.id)) {
            yield server;
          }
        }
      } on SocketException {
        // No network yet, and this socket is of no more use. The next attempt may do better.
        await rest;
      }
    }
  }

  /// Asks once and listens for a while.
  Stream<DiscoveredServer> _ask() async* {
    final socket = await _open();
    final timer = Timer(_interval, socket.close);
    try {
      socket
        ..broadcastEnabled = true
        ..send(question, InternetAddress('255.255.255.255'), port);
      await for (final event in socket) {
        final datagram = event == RawSocketEvent.read ? socket.receive() : null;
        if (datagram != null) {
          if (parseAnswer(datagram.data) case final DiscoveredServer server) {
            yield server;
          }
        }
      }
    } finally {
      timer.cancel();
      socket.close();
    }
  }

  static DiscoveredServer? parseAnswer(List<int> data) {
    try {
      final json = jsonDecode(utf8.decode(data)) as Map<String, Object?>;
      final address = json['Address']! as String;
      return addressCandidates(address).isEmpty
          ? null
          : DiscoveredServer(id: json['Id']! as String, name: json['Name']! as String, address: address);
    } on Object {
      return null;
    }
  }
}

/// Finds nobody, for development versions where the system asks its owner about every app that looks around at home.
class NoDiscovery implements ServerDiscovery {
  const NoDiscovery();

  @override
  Stream<DiscoveredServer> search() => const Stream.empty();
}
