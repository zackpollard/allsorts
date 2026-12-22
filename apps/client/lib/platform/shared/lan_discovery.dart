import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

/// Asks the local network for Jellyfin servers, using the server's own protocol.
class LanDiscovery implements ServerDiscovery {
  const LanDiscovery();

  static const _port = 7359;
  static const _question = 'who is JellyfinServer?';
  static const _attempts = 3;
  static const _interval = Duration(seconds: 2);

  @override
  Stream<DiscoveredServer> search() async* {
    final RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } on SocketException {
      return;
    }

    socket.broadcastEnabled = true;
    var asked = 0;
    void ask() {
      try {
        socket.send(utf8.encode(_question), InternetAddress('255.255.255.255'), _port);
      } on SocketException {
        // No network yet. The next attempt may do better.
      }
    }

    ask();
    final timer = Timer.periodic(_interval, (timer) => ++asked < _attempts ? ask() : socket.close());
    final seen = <String>{};
    try {
      await for (final event in socket) {
        final datagram = event == RawSocketEvent.read ? socket.receive() : null;
        final server = datagram == null ? null : parseAnswer(datagram.data);
        if (server != null && seen.add(server.id)) {
          yield server;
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
