import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

/// Everything a platform does its own way. Shared code never asks which platform
/// it is on; it reads what is supplied here.
abstract interface class ClientPlatform {
  /// How this device is listed on the server.
  String get deviceName;

  /// Changes when the device is updated. What was found out by trying holds only until then.
  String get software;

  KeyValueStore get store;

  DeviceClock get clock;

  PlaybackCapabilities get capabilities;

  VideoPlayer get player;

  /// Null where the player cannot be given lists of our own.
  PlaylistRelay? get relay;

  ServerDiscovery get discovery;

  /// The moving picture, filling the space it is given.
  Widget buildVideo(BuildContext context);

  Future<void> exit();
}
