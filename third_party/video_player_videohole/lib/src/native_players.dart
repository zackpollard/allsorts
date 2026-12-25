// Copyright 2026 Samsung Electronics Co., Ltd. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:isolate' show RawReceivePort;

import 'ffi_messages.dart';

/// The TV's players as the native side offers them. Each of these comes back when the TV is done with it, which can take a
/// minute. A test puts something else in its place.
///
/// It is sent to the isolates that make the calls, so it holds nothing.
class NativePlayers {
  const NativePlayers();

  VideoPlayerVideoholeFFIApi get _api => VideoPlayerVideoholeFFIApi();

  int initialize() => _api.initialize();

  /// Has every player tell [events] what happens to it.
  void listen(RawReceivePort events) {
    ffiInitializeApiDL();
    ffiRegisterEventPort(events.nativePort);
  }

  int create(CreateMessage message) => _api.create(message);
  int prepare(int id) => _api.prepare(id);
  String? describe(int id) => _api.describe(id);
  int play(int id) => _api.play(id);
  int pause(int id) => _api.pause(id);
  int seekTo(int id, int milliseconds) => _api.seekTo(id, milliseconds);
  int getPosition(int id) => _api.getPosition(id);
  DurationMessage getDuration(int id) => _api.duration(id);
  int setVolume(int id, double volume) => _api.setVolume(id, volume);
  int setPlaybackSpeed(int id, double speed) => _api.setPlaybackSpeed(id, speed);
  int setLooping(int id, bool isLooping) => _api.setLooping(id, isLooping);
  int setDisplayGeometry(int id, int x, int y, int width, int height) =>
      _api.setDisplayGeometry(id, x, y, width, height);
  TrackMessage getTrackInfo(int id, String type) => _api.getTrackInfo(id, type);
  int setTrackSelection(int id, int trackId, String type) => _api.setTrackSelection(id, trackId, type);

  /// Asks nothing of the player itself, so nobody waits for it.
  int retire(int id) => _api.retire(id);

  int dispose(int id) => _api.dispose(id);

  /// Asks nothing of the player itself either.
  int release(int id) => _api.release(id);
}
