import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../platform.dart';
import '../shared/file_store.dart';
import '../shared/lan_discovery.dart';
import '../shared/linux_clock.dart';
import '../shared/playlist_relay.dart';
import 'tizen_capabilities.dart';
import 'tizen_player.dart';
import 'tv_facts.dart';

class TizenPlatform implements ClientPlatform {
  TizenPlatform._({required this.deviceName, required this.software, required this.store, required this.capabilities});

  static const _device = TvDevice();

  static Future<TizenPlatform> load(Logger logger) async {
    final facts = await _device.describe();
    final directory = facts['dataDirectory'] as String?;
    if (directory == null) {
      throw StateError('The TV did not name a data directory: $facts');
    }

    final store = await FileStore.open(Directory(directory));
    final software = facts['software'] as String? ?? '';
    final model = facts['model'] as String? ?? '';
    TvDecoders? decoders;
    try {
      decoders = await _device.askDecoders(
        video: videoQuestions,
        sound: soundQuestions,
        store: store,
        software: software,
      );
    } on Exception catch (error, stack) {
      logger.error('The TV was not asked what it decodes', error, stack);
    }
    return TizenPlatform._(
      deviceName: 'Samsung TV $model'.trim(),
      software: software,
      store: store,
      capabilities: tizenCapabilities(TvFacts.of(facts, decoders: decoders)),
    );
  }

  @override
  final String deviceName;

  @override
  final String software;

  @override
  final KeyValueStore store;

  @override
  final DeviceClock clock = LinuxClock();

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
