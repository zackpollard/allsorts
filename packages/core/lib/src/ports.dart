import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import 'constants.dart';
import 'time_zones.dart';

/// Small settings that survive a restart. Reads are immediate, from memory.
abstract interface class KeyValueStore {
  String? read(String key);

  Future<void> write(String key, String? value);

  /// Forgets every key that starts with [prefix].
  Future<void> removeAll(String prefix);

  /// Completes when all that was written so far survives a restart, or could not be kept.
  Future<void> flush();
}

/// The clocks of a device.
abstract interface class DeviceClock {
  /// The time of day, as far as the device knows it. It may be set at any moment.
  DateTime now();

  /// How long the device has been on, asleep or not.
  Duration get uptime;

  /// Whether it knows how far it is from UTC.
  bool get hasTimeZone;

  /// Whether an app can have a time zone of its own.
  bool get canSetTimeZone;

  /// Has all local times follow [rule], one of [timeZones], or the device again.
  void setTimeZone(String? rule);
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
  /// Ends with [SearchRefused] where the device does not let this app do so.
  Stream<DiscoveredServer> search();
}

/// Whoever owns the device has said no when it asked whether this app may look around at home. It cannot reach a server
/// there by its address either.
class SearchRefused implements Exception {
  const SearchRefused({required this.openSettings});

  /// Shows where to change that.
  final Future<void> Function() openSettings;
}

/// The other apps of a device.
abstract interface class OtherApps {
  /// Shows a page of the internet in one of them, which takes the place of this app until someone leaves it. Returns
  /// whether there was one that opened.
  Future<bool> open(Uri page);
}

class FilePart {
  const FilePart({required this.bytes, required this.start, required this.total});

  final Uint8List bytes;

  /// Where in the file [bytes] begin.
  final int start;

  /// Length of the whole file.
  final int total;
}

/// Reads files from the server in parts.
abstract interface class FileReader {
  /// The bytes from [start] up to [end], or the whole file when the server does not do parts.
  /// Throws [ServerUnreachable], [RequestRejected], or [FileTooLarge] for a whole file beyond [wholeLimit].
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  });
}

/// The server only offers a file whole, and it is more than a TV can hold.
class FileTooLarge implements Exception {
  const FileTooLarge();
}

typedef ClientFactory = JellyfinClient Function(ServerRoute route, {String? token});
