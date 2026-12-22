import 'package:jellyfin_api/jellyfin_api.dart';

/// Small settings that survive a restart. Reads are immediate, from memory.
abstract interface class KeyValueStore {
  String? read(String key);

  Future<void> write(String key, String? value);
}

abstract interface class Logger {
  void debug(String message);

  void error(String message, [Object? error, StackTrace? stack]);
}

class DiscoveredServer {
  const DiscoveredServer({required this.id, required this.name, required this.address});

  final String id;
  final String name;

  /// As the server's owner wrote it, so possibly without `https://`.
  final String address;
}

/// Finds servers on the local network.
abstract interface class ServerDiscovery {
  Stream<DiscoveredServer> search();
}

typedef ClientFactory = JellyfinClient Function(Uri baseUrl, {String? token});
