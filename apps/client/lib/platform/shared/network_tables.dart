import 'dart:async';
import 'dart:io';
import 'dart:math';

/// What Linux counts of all that comes in over the network, for players that say nothing about it.
class NetworkTables {
  /// About what comes from the [server].
  NetworkTables(this._server, {Future<String> Function(String path)? read}) : _read = read ?? _readFile;

  final Uri _server;
  final Future<String> Function(String path) _read;

  /// Where that is. Null as long as nobody knows.
  List<InternetAddress>? _addresses;
  late final Future<void> _search = _findAddresses();

  Future<({int? received, int? waiting})> look() async {
    // This takes long when the line is gone, and that is when the rest matters most.
    unawaited(_search);
    final [counters, connections, newerConnections] = await Future.wait(
      const ['/proc/net/dev', '/proc/net/tcp', '/proc/net/tcp6'].map(_read),
    );
    return (
      received: countReceived(counters),
      waiting: findWaiting('$connections\n$newerConnections', port: _server.port, addresses: _addresses),
    );
  }

  Future<void> _findAddresses() async {
    try {
      _addresses = await InternetAddress.lookup(_server.host);
    } on SocketException {
      // Then the port has to do.
    }
  }

  static Future<String> _readFile(String path) async {
    try {
      return await File(path).readAsString();
    } on FileSystemException {
      return '';
    }
  }
}

final _networkCounter = RegExp(r'^\s*(?:eth|wlan)\d+:\s*(\d+)', multiLine: true);

/// The bytes that came in over cable and Wi-Fi, from the table that the TV keeps in `/proc/net/dev`.
int? countReceived(String table) {
  final counters = _networkCounter.allMatches(table).map((match) => int.parse(match[1]!));
  return counters.isEmpty ? null : counters.reduce((a, b) => a + b);
}

final _connection = RegExp(
  r'^\s*\d+: [0-9A-F]+:[0-9A-F]+ ([0-9A-F]+):([0-9A-F]+) (\w+) [0-9A-F]+:([0-9A-F]+)',
  multiLine: true,
);
final _itself = RegExp(r'^(?:0{16}F{4}0{4})?0100007F$|^0{24}01000000$');
const _listening = '0A';

/// Comes before an older address in the table of the newer ones.
const _olderAddress = '0000000000000000FFFF0000';

/// The most bytes that wait in any connection to a server for whoever reads from it, from the tables that the TV keeps in
/// `/proc/net/tcp` and `/proc/net/tcp6`. Null when they have no such connection. Other apps reach other servers at the
/// same [port], so without the [addresses] of this one, theirs count as well.
int? findWaiting(String table, {required int port, List<InternetAddress>? addresses}) {
  final names = addresses?.map(_toTableName).toSet();
  final waiting = _connection
      .allMatches(table)
      .where((match) => int.parse(match[2]!, radix: 16) == port)
      .where((match) => names == null || names.contains(match[1]!.replaceFirst(_olderAddress, '')))
      .where((match) => match[3] != _listening && !_itself.hasMatch(match[1]!))
      .map((match) => int.parse(match[4]!, radix: 16));
  return waiting.isEmpty ? null : waiting.reduce(max);
}

/// These tables have an address in groups of four bytes, each of them back to front.
String _toTableName(InternetAddress address) {
  final bytes = address.rawAddress;
  return [
    for (var group = 0; group < bytes.length; group += 4)
      for (var byte = group + 3; byte >= group; byte--) bytes[byte].toRadixString(16).padLeft(2, '0'),
  ].join().toUpperCase();
}
