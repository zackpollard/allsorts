import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../../constants.dart';

/// The media controls of a computer or an iPhone, which the program around the app talks to: `media_controls.cc` of
/// `linux/runner` and of `windows/runner`, and `apple/shared/MediaControls.swift`.
class HostControls implements MediaControls {
  HostControls() {
    _channel.setMethodCallHandler(_onAsked);
  }

  static const _channel = MethodChannel('client/controls');

  final _requests = StreamController<ControlRequest>.broadcast();
  PlayingTitle? _title;
  int _number = 0;

  @override
  Stream<ControlRequest> get requests => _requests.stream;

  @override
  bool get showsQueue => false;

  @override
  bool get showsOthers => false;

  @override
  Future<void> show(NowPlaying? playing) {
    final before = _title;
    final title = _title = playing?.title;
    if (playing == null || title == null) {
      return _channel.invokeMethod<void>('clear');
    }

    if (title.id != before?.id) {
      _number++;
    }
    return _channel.invokeMethod<void>('show', {
      // With its picture, so only when it is another one.
      if (!identical(title, before)) 'title': _describe(title),
      'isMoving': playing.status == PlayingStatus.playing,
      'isPaused': playing.status == PlayingStatus.paused,
      'position': playing.position.inMicroseconds,
      'speed': playing.speed,
      'slowest': playing.speeds.first,
      'fastest': playing.speeds.last,
      'hasNext': playing.hasNext,
      'hasPrevious': playing.hasPrevious,
      'canSeek': playing.canSeek,
      'skipBack': playing.skipBack.inMicroseconds,
      'skipForward': playing.skipForward.inMicroseconds,
      'volume': playing.volume,
    });
  }

  /// The number stands for the id, which would name something on the server.
  Map<String, Object?> _describe(PlayingTitle title) => {
    'number': _number,
    'isVideo': title.isVideo,
    'name': title.name ?? appName,
    'detail': title.detail,
    'album': title.album,
    'picture': title.picture,
    'length': title.length?.inMicroseconds,
  };

  Future<void> _onAsked(MethodCall call) async => _requests.add(switch ((call.method, call.arguments)) {
    ('skip', final int by) => ControlSkip(Duration(microseconds: by)),
    ('seek', final int to) => ControlSeek(Duration(microseconds: to)),
    ('speed', final double speed) => ControlSpeed(speed),
    ('volume', final double volume) => ControlVolume(volume),
    (final button, _) => ControlPress(ControlButton.values.byName(button)),
  });
}
