import '../ports.dart';
import 'account.dart';
import 'server_connector.dart';

/// Looks on the local network for the server of [account], in case it answers at another address by now.
/// Returns null when it does not.
///
/// Anything on the network can say that it is this server. So ask before the sign-in goes there.
Future<ServerInfo?> findMovedServer(
  Account account, {
  required ServerDiscovery discovery,
  required ServerConnector connector,
}) async {
  await for (final nearby in discovery.search()) {
    if (nearby.id != account.serverId) {
      continue;
    }

    try {
      final server = await connector.connect(nearby.address);
      if (server.id == account.serverId && server.baseUrl != account.baseUrl) {
        return server;
      }
    } on ConnectException {
      continue;
    }
  }
  return null;
}
