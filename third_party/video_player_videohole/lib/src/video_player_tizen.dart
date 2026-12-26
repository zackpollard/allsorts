// Copyright 2023 Samsung Electronics Co., Ltd. All rights reserved.
// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate' show RawReceivePort;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:tizen_window_manager/tizen_window_manager.dart';

import '../video_player_platform_interface.dart';
import 'ffi_messages.dart';
import 'native_players.dart';
import 'player_line.dart';
import 'tracks.dart';

class _SeekOperation {
  _SeekOperation({required this.position, required this.completers});

  Duration position;
  final List<Completer<void>> completers;
}

/// An implementation of [VideoPlayerPlatform] that uses FFI for all methods.
class VideoPlayerTizen extends VideoPlayerPlatform {
  /// Create a new VideoPlayerTizen instance.
  VideoPlayerTizen({NativePlayers native = const NativePlayers()}) : _native = native, super();

  final NativePlayers _native;

  final VideoPlayerVideoholeFFIApi _ffiApi = VideoPlayerVideoholeFFIApi();

  /// The players that are still being disposed. A TV has decoders for one or two, so the next one waits for them. One
  /// that is made beside them slows the whole TV down, for as long as it is there.
  final Set<Future<void>> _disposals = <Future<void>>{};

  /// How long. A player that waits for a server lets go after 30 seconds. From one that hangs for longer the TV has to
  /// take what the next one needs.
  static const Duration _disposalLimit = Duration(seconds: 40);

  /// How often players have said something by themselves.
  static int eventCount = 0;

  /// Whether this TV takes the window only from the thread that draws. Nobody could try that on every version of Tizen.
  bool _needsThisThread = false;

  final Map<int, PlayerLine> _lines = <int, PlayerLine>{};

  /// Questions where a player is that wait for an answer. While it is busy, everyone who asks gets the same one.
  final Map<int, Future<int>> _positions = <int, Future<int>>{};

  /// Runs [call] beside the thread that draws the screen, after what this player was told before. Fails with [code]
  /// when the player says no. Only what can be sent to another isolate may be used in it.
  Future<T> _run<T>(int playerId, String name, T Function() call) async {
    final PlayerLine? line = _lines[playerId];
    if (line == null) {
      throw PlatformException(code: 'FFI_CLOSED', message: '$name after player $playerId was closed');
    }

    return line.run(name, call);
  }

  Future<void> _tell(int playerId, String name, String code, int Function() call) async {
    final int result = await _run(playerId, name, call);
    if (result != 0) {
      throw PlatformException(code: code, message: 'FFI $name failed with code: $result');
    }
  }

  /// Fetches the window geometry via the tizen_window_manager plugin.
  ///
  /// Returns null if the geometry is not available.
  Future<Map<Object?, Object?>?> _getWindowGeometry() async {
    try {
      final Map<String, int> geometry = await WindowManager.getGeometry();
      return Map<Object?, Object?>.from(geometry);
    } on Exception {
      return null;
    }
  }

  @override
  Future<void> init() async {
    final int result = _native.initialize();
    if (result != 0) {
      throw PlatformException(
        code: 'FFI_INITIALIZE_FAILED',
        message: 'FFI initialize failed with code: $result',
      );
    }
  }

  @override
  Future<void> dispose(int playerId) async {
    _completeSeeksWithError(
      playerId,
      PlatformException(
        code: 'FFI_SEEK_TO_CANCELLED',
        message: 'seekTo was cancelled because player $playerId was disposed',
      ),
    );

    final StreamController<VideoEvent>? controller = _eventControllers.remove(
      playerId,
    );
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }

    final PlayerLine? line = _lines.remove(playerId);
    if (_native.retire(playerId) != 0 || line == null) {
      return;
    }

    final Future<void> disposal = _finish(playerId, line).timeout(_disposalLimit, onTimeout: () {});
    final Future<void> end = disposal.then<void>((_) {}, onError: (_) {});
    _disposals.add(end);
    unawaited(end.whenComplete(() => _disposals.remove(end)));
    await disposal;
  }

  Future<void> _finish(int playerId, PlayerLine line) async {
    try {
      await line.run('dispose', _Calls.dispose(_native, playerId));
    } finally {
      _native.release(playerId);
      await line.close();
    }
  }

  @override
  Future<int?> create(DataSource dataSource) async {
    _ensureEventPortRegistered();

    // It is there by the time the player is.
    final line = PlayerLine();
    final message = CreateMessage();

    switch (dataSource.sourceType) {
      case DataSourceType.asset:
        message.asset = dataSource.asset;
        message.packageName = dataSource.package;
      case DataSourceType.network:
        message.uri = dataSource.uri;
        message.formatHint = _videoFormatStringMap[dataSource.formatHint];
        message.httpHeaders = dataSource.httpHeaders;
        message.drmConfigs = dataSource.drmConfigs?.toMap();
        message.playerOptions = dataSource.playerOptions;
      case DataSourceType.file:
      case DataSourceType.contentUri:
        message.uri = dataSource.uri;
    }

    message.windowGeometry = await _getWindowGeometry();
    while (_disposals.isNotEmpty) {
      await Future.wait(_disposals.toList());
    }

    try {
      final int playerId = await _make(line, message);
      if (playerId < 0) {
        throw PlatformException(
          code: 'FFI_CREATE_FAILED',
          message: 'FFI create failed with code: $playerId',
        );
      }

      _lines[playerId] = line;
      return playerId;
    } on Object catch (error) {
      line.close().ignore();
      throw error is PlatformException
          ? error
          : PlatformException(code: 'FFI_CREATE_FAILED', message: 'FFI create failed: $error');
    }
  }

  /// Makes a dozen calls to the TV, so the thread that draws leaves it to [line].
  Future<int> _make(PlayerLine line, CreateMessage message) async {
    if (!_needsThisThread) {
      try {
        final int playerId = await line.run('create', _Calls.create(_native, message));
        if (playerId >= 0) {
          return playerId;
        }
      } on PlatformException {
        // The thread that draws may have more luck.
      }
    }

    final watch = Stopwatch()..start();
    final int playerId = _native.create(message);
    PlayerLine.onCall?.call('create on the thread that draws', Future.value(watch.elapsed));
    _needsThisThread = playerId >= 0;
    return playerId;
  }

  @override
  Future<void> prepare(int playerId) async {
    await _tell(playerId, 'prepare', 'FFI_PREPARE_FAILED', _Calls.prepare(_native, playerId));
  }

  Future<void> _describe(int playerId) async {
    try {
      final String? facts = await _run(playerId, 'describe', _Calls.describe(_native, playerId));
      if (facts != null) {
        _eventControllers[playerId]?.add(_parseVideoEventFromMap(jsonDecode(facts) as Map<String, dynamic>));
      }
    } on PlatformException catch (error) {
      _eventControllers[playerId]?.addError(error);
    }
  }

  void _ensureEventPortRegistered() {
    if (_eventPort == null) {
      _eventPort = RawReceivePort();

      _eventPort!.handler = (dynamic message) {
        eventCount++;
        try {
          if (message is List && message.length == 2) {
            final receivingPlayerId = message[0] as int;
            final eventJson = message[1] as String;

            final eventMap = jsonDecode(eventJson) as Map<String, dynamic>;

            // No callback asks the player anything, because it may run on the thread that draws.
            if (eventMap['event'] == 'prepared') {
              unawaited(_describe(receivingPlayerId));
              return;
            }

            if (eventMap['event'] == 'completed') {
              // One that is over but not paused does nothing when it is told to play again.
              _run(receivingPlayerId, 'pause', _Calls.pause(_native, receivingPlayerId)).ignore();
            }

            if (eventMap['event'] == 'seekCompleted') {
              _handleSeekCompleted(receivingPlayerId);
              return;
            }

            final StreamController<VideoEvent>? controller = _eventControllers[receivingPlayerId];

            if (eventMap['event'] == 'error') {
              final exception = PlatformException(
                code: eventMap['code'] as String? ?? 'unknown',
                message: eventMap['message'] as String?,
              );

              _completeSeeksWithError(receivingPlayerId, exception);

              if (controller != null && !controller.isClosed) {
                controller.addError(exception);
              }
              return;
            }

            if (controller != null && !controller.isClosed) {
              final VideoEvent videoEvent = _parseVideoEventFromMap(eventMap);
              controller.add(videoEvent);
            }
          }
        } catch (e, stackTrace) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: PlatformException(
                code: 'FFI_EVENT_PROCESSING_FAILED',
                message: 'Failed to process FFI event',
              ),
              stack: stackTrace,
            ),
          );
        }
      };

      _native.listen(_eventPort!);
    }
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {
    await _tell(playerId, 'setLooping', 'FFI_SET_LOOPING_FAILED', _Calls.setLooping(_native, playerId, looping));
  }

  @override
  Future<void> play(int playerId) async {
    await _tell(playerId, 'play', 'FFI_PLAY_FAILED', _Calls.play(_native, playerId));
  }

  @override
  Future<bool> setActivate(int playerId) async {
    final int result = _ffiApi.setActivate(playerId);
    if (result != 0) {
      throw PlatformException(
        code: 'FFI_SET_ACTIVATE_FAILED',
        message: 'FFI setActivate failed with code: $result',
      );
    }
    return true;
  }

  @override
  Future<bool> setDeactivate(int playerId) async {
    final int result = _ffiApi.setDeactivate(playerId);
    if (result != 0) {
      throw PlatformException(
        code: 'FFI_SET_DEACTIVATE_FAILED',
        message: 'FFI setDeactivate failed with code: $result',
      );
    }
    return true;
  }

  @override
  Future<void> pause(int playerId) async {
    await _tell(playerId, 'pause', 'FFI_PAUSE_FAILED', _Calls.pause(_native, playerId));
  }

  @override
  Future<void> setVolume(int playerId, double volume) async {
    await _tell(playerId, 'setVolume', 'FFI_SET_VOLUME_FAILED', _Calls.setVolume(_native, playerId, volume));
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    assert(speed > 0);
    await _tell(playerId, 'setPlaybackSpeed', 'FFI_SET_PLAYBACK_SPEED_FAILED', _Calls.setPlaybackSpeed(_native, playerId, speed));
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    _ensureEventPortRegistered();

    final completer = Completer<void>();

    if (_activeSeeks.containsKey(playerId)) {
      final _SeekOperation pendingSeek = _pendingSeeks.putIfAbsent(
        playerId,
        () => _SeekOperation(position: position, completers: <Completer<void>>[]),
      );
      pendingSeek.position = position;
      pendingSeek.completers.add(completer);
      return completer.future;
    }

    unawaited(_startSeek(playerId, position, <Completer<void>>[completer]));
    return completer.future;
  }

  @override
  Future<List<VideoTrack>> getVideoTracks(int playerId) async {
    final TrackMessage message = await _run(playerId, 'getTrackInfo', _Calls.getTrackInfo(_native, playerId, 'video'));

    final videoTracks = <VideoTrack>[];
    for (final Map<Object?, Object?>? trackMap in message.tracks) {
      final trackId = trackMap!['trackId']! as int;
      final bitrate = trackMap['bitrate']! as int;
      final width = trackMap['width']! as int;
      final height = trackMap['height']! as int;

      videoTracks.add(
        VideoTrack(
          trackId: trackId,
          width: width,
          height: height,
          bitrate: bitrate,
        ),
      );
    }

    return videoTracks;
  }

  @override
  Future<List<AudioTrack>> getAudioTracks(int playerId) async {
    final TrackMessage message = await _run(playerId, 'getTrackInfo', _Calls.getTrackInfo(_native, playerId, 'audio'));

    final audioTracks = <AudioTrack>[];
    for (final Map<Object?, Object?>? trackMap in message.tracks) {
      final trackId = trackMap!['trackId']! as int;
      final language = trackMap['language']! as String;
      final channel = trackMap['channel']! as int;
      final bitrate = trackMap['bitrate']! as int;

      audioTracks.add(
        AudioTrack(
          trackId: trackId,
          language: language,
          channel: channel,
          bitrate: bitrate,
        ),
      );
    }

    return audioTracks;
  }

  @override
  Future<List<TextTrack>> getTextTracks(int playerId) async {
    final TrackMessage message = await _run(playerId, 'getTrackInfo', _Calls.getTrackInfo(_native, playerId, 'text'));

    final textTracks = <TextTrack>[];
    for (final Map<Object?, Object?>? trackMap in message.tracks) {
      final trackId = trackMap!['trackId']! as int;
      final language = trackMap['language']! as String;

      textTracks.add(TextTrack(trackId: trackId, language: language));
    }

    return textTracks;
  }

  @override
  Future<bool> setTrackSelection(int playerId, Track track) async {
    await _tell(playerId, 'setTrackSelection', 'FFI_SET_TRACK_SELECTION_FAILED', _Calls.setTrackSelection(_native, playerId, track.trackId, track.trackType.name));
    return true;
  }

  @override
  Future<DurationRange> getDuration(int playerId) async {
    final DurationMessage message = await _run(playerId, 'getDuration', _Calls.getDuration(_native, playerId));
    return DurationRange(
      Duration(milliseconds: message.durationRange?[0] ?? 0),
      Duration(milliseconds: message.durationRange?[1] ?? 0),
    );
  }

  @override
  Future<Duration> getPosition(int playerId) async {
    final int positionMs = await (_positions[playerId] ??= _askPosition(playerId));
    if (positionMs < 0) {
      throw PlatformException(
        code: 'FFI_GET_POSITION_FAILED',
        message: 'FFI getPosition failed with code: $positionMs',
      );
    }
    return Duration(milliseconds: positionMs);
  }

  Future<int> _askPosition(int playerId) async {
    try {
      return await _run(playerId, 'getPosition', _Calls.getPosition(_native, playerId));
    } finally {
      _positions.remove(playerId)?.ignore();
    }
  }

  RawReceivePort? _eventPort;

  final Map<int, StreamController<VideoEvent>> _eventControllers =
      <int, StreamController<VideoEvent>>{};

  final Map<int, _SeekOperation> _activeSeeks = <int, _SeekOperation>{};
  final Map<int, _SeekOperation> _pendingSeeks = <int, _SeekOperation>{};

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    _ensureEventPortRegistered();

    return _eventControllers
        .putIfAbsent(playerId, () => StreamController<VideoEvent>.broadcast())
        .stream;
  }

  VideoEvent _parseVideoEventFromMap(Map<String, dynamic> map) {
    switch (map['event']) {
      case 'initialized':
      case 'restored':
        final durationVal = map['duration'] as List<dynamic>?;
        VideoEventType videoEventType;
        if (map['event'] == 'initialized') {
          videoEventType = VideoEventType.initialized;
        } else {
          videoEventType = VideoEventType.restored;
        }
        return VideoEvent(
          eventType: videoEventType,
          duration: DurationRange(
            Duration(milliseconds: durationVal?[0] as int? ?? 0),
            Duration(milliseconds: durationVal?[1] as int? ?? 0),
          ),
          size: Size(
            (map['width'] as num?)?.toDouble() ?? 0.0,
            (map['height'] as num?)?.toDouble() ?? 0.0,
          ),
        );
      case 'completed':
        return VideoEvent(eventType: VideoEventType.completed);
      case 'bufferingUpdate':
        final value = map['value']! as int;
        return VideoEvent(
          buffered: value,
          eventType: VideoEventType.bufferingUpdate,
        );
      case 'bufferingStart':
        return VideoEvent(eventType: VideoEventType.bufferingStart);
      case 'bufferingEnd':
        return VideoEvent(eventType: VideoEventType.bufferingEnd);
      case 'subtitleUpdate':
        return VideoEvent(
          eventType: VideoEventType.subtitleUpdate,
          text: map['text']! as String,
        );
      case 'isPlayingStateUpdate':
        return VideoEvent(
          eventType: VideoEventType.isPlayingStateUpdate,
          isPlaying: map['isPlaying']! as bool,
        );
      default:
        return VideoEvent(eventType: VideoEventType.unknown);
    }
  }

  @override
  Widget buildView(int playerId) {
    return Texture(textureId: playerId);
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {
    final int result = _ffiApi.setMixWithOthers(mixWithOthers);
    if (result != 0) {
      throw PlatformException(
        code: 'FFI_SET_MIX_WITH_OTHERS_FAILED',
        message: 'FFI setMixWithOthers failed with code: $result',
      );
    }
  }

  @override
  Future<void> setDisplayGeometry(
    int playerId,
    int x,
    int y,
    int width,
    int height,
  ) async {
    await _tell(playerId, 'setDisplayGeometry', 'FFI_SET_DISPLAY_GEOMETRY_FAILED', _Calls.setDisplayGeometry(_native, playerId, x, y, width, height));
  }

  @override
  Future<void> suspend(int playerId) async {
    final int result = _ffiApi.suspend(playerId);
    if (result != 0) {
      throw PlatformException(
        code: 'FFI_SUSPEND_FAILED',
        message: 'FFI suspend failed with code: $result',
      );
    }
  }

  @override
  Future<void> restore(
    int playerId, {
    DataSource? dataSource,
    int resumeTime = -1,
  }) async {
    CreateMessage? message;
    if (dataSource != null) {
      message = CreateMessage();

      switch (dataSource.sourceType) {
        case DataSourceType.asset:
          message.asset = dataSource.asset;
          message.packageName = dataSource.package;
        case DataSourceType.network:
          message.uri = dataSource.uri;
          message.formatHint = _videoFormatStringMap[dataSource.formatHint];
          message.httpHeaders = dataSource.httpHeaders;
          message.drmConfigs = dataSource.drmConfigs?.toMap();
          message.playerOptions = dataSource.playerOptions;
        case DataSourceType.file:
        case DataSourceType.contentUri:
          message.uri = dataSource.uri;
      }
    }
    message?.windowGeometry = await _getWindowGeometry();

    final int result = _ffiApi.restore(playerId, message, resumeTime);
    if (result != 0) {
      throw PlatformException(
        code: 'FFI_RESTORE_FAILED',
        message: 'FFI restore failed with code: $result',
      );
    }
  }

  @override
  Future<bool> setDisplayRotate(int playerId, DisplayRotation rotation) async {
    final int result = _ffiApi.setDisplayRotate(playerId, rotation.index);
    if (result != 0) {
      throw PlatformException(
        code: 'FFI_SET_DISPLAY_ROTATE_FAILED',
        message: 'FFI setDisplayRotate failed with code: $result',
      );
    }
    return true;
  }

  Future<void> _startSeek(
    int playerId,
    Duration position,
    List<Completer<void>> completers,
  ) async {
    final seek = _SeekOperation(
      position: position,
      completers: completers,
    );

    _activeSeeks[playerId] = seek;

    try {
      final int result = await _run(playerId, 'seekTo', _Calls.seekTo(_native, playerId, position.inMilliseconds));
      if (result != 0) {
        if (identical(_activeSeeks[playerId], seek)) {
          _activeSeeks.remove(playerId);
        }

        _completeSeekWithError(
          seek,
          PlatformException(
            code: 'FFI_SEEK_TO_FAILED',
            message: 'FFI seekTo failed with code: $result',
          ),
        );

        _startPendingSeekIfAny(playerId);
        return;
      }
    } catch (e, stackTrace) {
      if (identical(_activeSeeks[playerId], seek)) {
        _activeSeeks.remove(playerId);
      }

      _completeSeekWithError(
        seek,
        e is PlatformException
            ? e
            : PlatformException(
                code: 'FFI_SEEK_TO_FAILED',
                message: 'FFI seekTo failed',
                details: e.toString(),
              ),
        stackTrace,
      );

      _startPendingSeekIfAny(playerId);
    }
  }

  void _handleSeekCompleted(int playerId) {
    final _SeekOperation? completedSeek = _activeSeeks.remove(playerId);
    if (completedSeek == null) {
      return;
    }

    _completeSeek(completedSeek);
    _startPendingSeekIfAny(playerId);
  }

  void _completeSeek(_SeekOperation seek) {
    for (final Completer<void> completer in seek.completers) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  void _completeSeekWithError(
    _SeekOperation seek,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    for (final Completer<void> completer in seek.completers) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }
  }

  void _completeSeeksWithError(
    int playerId,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    final _SeekOperation? activeSeek = _activeSeeks.remove(playerId);
    if (activeSeek != null) {
      _completeSeekWithError(activeSeek, error, stackTrace);
    }

    final _SeekOperation? pendingSeek = _pendingSeeks.remove(playerId);
    if (pendingSeek != null) {
      _completeSeekWithError(pendingSeek, error, stackTrace);
    }
  }

  void _startPendingSeekIfAny(int playerId) {
    if (_activeSeeks.containsKey(playerId)) {
      return;
    }

    final _SeekOperation? pendingSeek = _pendingSeeks.remove(playerId);
    if (pendingSeek != null) {
      unawaited(_startSeek(playerId, pendingSeek.position, pendingSeek.completers));
    }
  }

  static const Map<VideoFormat, String> _videoFormatStringMap = <VideoFormat, String>{
    VideoFormat.ss: 'ss',
    VideoFormat.hls: 'hls',
    VideoFormat.dash: 'dash',
    VideoFormat.other: 'other',
  };
}

/// The calls that a [PlayerLine] makes. Made here, because a function takes along everything that is around it where it
/// is written, and the plugin itself cannot be sent to another isolate.
abstract final class _Calls {
  static int Function() create(NativePlayers native, CreateMessage message) =>
      () => native.create(message);
  static int Function() prepare(NativePlayers native, int id) =>
      () => native.prepare(id);
  static String? Function() describe(NativePlayers native, int id) =>
      () => native.describe(id);
  static int Function() play(NativePlayers native, int id) =>
      () => native.play(id);
  static int Function() pause(NativePlayers native, int id) =>
      () => native.pause(id);
  static int Function() seekTo(NativePlayers native, int id, int milliseconds) =>
      () => native.seekTo(id, milliseconds);
  static int Function() getPosition(NativePlayers native, int id) =>
      () => native.getPosition(id);
  static DurationMessage Function() getDuration(NativePlayers native, int id) =>
      () => native.getDuration(id);
  static int Function() setVolume(NativePlayers native, int id, double volume) =>
      () => native.setVolume(id, volume);
  static int Function() setPlaybackSpeed(NativePlayers native, int id, double speed) =>
      () => native.setPlaybackSpeed(id, speed);
  static int Function() setLooping(NativePlayers native, int id, bool isLooping) =>
      () => native.setLooping(id, isLooping);
  static int Function() setDisplayGeometry(NativePlayers native, int id, int x, int y, int width, int height) =>
      () => native.setDisplayGeometry(id, x, y, width, height);
  static TrackMessage Function() getTrackInfo(NativePlayers native, int id, String type) =>
      () => native.getTrackInfo(id, type);
  static int Function() setTrackSelection(NativePlayers native, int id, int trackId, String type) =>
      () => native.setTrackSelection(id, trackId, type);
  static int Function() dispose(NativePlayers native, int id) =>
      () => native.dispose(id);
}
