import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../../constants.dart';

/// The media session of this app, which `Controls.kt` keeps. Android shows it to remotes, voice assistants, headphones
/// and phones.
class AndroidControls implements MediaControls {
  AndroidControls() {
    _channel.setMethodCallHandler((call) async => _ask(call.method, call.arguments));
  }

  static const _channel = MethodChannel('client/controls');

  final _requests = StreamController<ControlRequest>.broadcast(sync: true);
  NowPlaying? _shown;

  @override
  Stream<ControlRequest> get requests => _requests.stream;

  @override
  Future<void> show(NowPlaying? playing) {
    final before = _shown;
    _shown = playing;
    return _channel.invokeMethod<void>('show', playing == null ? null : _describe(playing, before: before));
  }

  /// The title goes over only when it is another one, because it brings a picture.
  Map<String, Object?> _describe(NowPlaying playing, {required NowPlaying? before}) => {
    if (!identical(playing.title, before?.title)) 'title': _describeTitle(playing.title),
    'status': playing.status.name,
    'position': playing.position.inMilliseconds,
    'speed': playing.speed,
    'hasSpeeds': playing.speeds.length > 1,
    'hasNext': playing.hasNext,
    'hasPrevious': playing.hasPrevious,
    'canSeek': playing.canSeek,
  };

  Map<String, Object?> _describeTitle(PlayingTitle title) => {
    'id': title.id,
    'name': title.name ?? appName,
    'detail': title.detail,
    'album': title.album,
    'length': title.length?.inMilliseconds,
    'picture': title.picture,
  };

  void _ask(String what, Object? how) {
    final shown = _shown;
    if (shown == null) {
      return;
    }

    _requests.add(switch (what) {
      'forward' => ControlSkip(shown.skipForward),
      'back' => ControlSkip(-shown.skipBack),
      'seek' => ControlSeek(Duration(milliseconds: how! as int)),
      'speed' => ControlSpeed(how! as double),
      _ => ControlPress(ControlButton.values.byName(what)),
    });
  }
}
