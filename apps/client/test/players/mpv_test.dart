@Tags(['players'])
library;

import 'dart:io';

import 'package:client/platform/shared/mpv/mpv.dart';
import 'package:client/platform/shared/mpv/mpv_player.dart';
import 'package:flutter_test/flutter_test.dart';

import '../harness.dart';
import 'player_promises.dart';

/// Pictures and sound go nowhere, at the pace at which someone would see and hear them.
const _nowhere = {'vo': 'null', 'ao': 'null', 'hwdec': 'no'};

class _NoScreen implements MpvScreen {
  @override
  Future<void> attach(int player) async {}

  @override
  void clear() {}
}

void main() => describePlayer(
  () async => MpvPlayer(
    await Mpv.open(Platform.environment['MPV_LIBRARY']!, options: const {...mpvOptions, ..._nowhere}),
    screen: _NoScreen(),
    logger: MemoryLogger(),
  ),
  videos: Directory(Platform.environment['TEST_VIDEOS']!),
);
