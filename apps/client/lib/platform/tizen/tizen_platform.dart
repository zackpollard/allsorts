import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform.dart';
import '../shared/file_store.dart';
import '../shared/lan_discovery.dart';
import '../shared/playlist_relay.dart';
import 'tizen_capabilities.dart';
import 'tizen_player.dart';

class TizenPlatform implements ClientPlatform {
  TizenPlatform._({required this.deviceName, required this.store, required this.capabilities});

  /// Answered by `tizen/App.cs`, because only the .NET side can ask the TV.
  static const _device = MethodChannel('client/device');

  static Future<TizenPlatform> load() async {
    final facts = (await _device.invokeMapMethod<String, String>('describe')) ?? const {};
    final directory = facts['dataDirectory'];
    if (directory == null) {
      throw StateError('The TV did not name a data directory');
    }

    return TizenPlatform._(
      deviceName: 'Samsung TV ${facts['model'] ?? ''}'.trim(),
      store: await FileStore.open(Directory(directory)),
      capabilities: tizenCapabilities(facts['platformVersion'] ?? ''),
    );
  }

  @override
  final String deviceName;

  @override
  final KeyValueStore store;

  @override
  final TizenVideoPlayer player = TizenVideoPlayer();

  @override
  final PlaylistRelay relay = LoopbackRelay();

  @override
  final PlaybackCapabilities capabilities;

  @override
  ServerDiscovery get discovery => const LanDiscovery();

  @override
  Widget buildVideo(BuildContext context) => TizenVideoView(player: player);

  @override
  Future<void> exit() => SystemNavigator.pop();
}
