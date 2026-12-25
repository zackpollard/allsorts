import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../shared/media_tree_host.dart';

/// The media session of this app, which `Controls.kt` keeps on a TV and `Outside.kt` on a phone. Android shows it to
/// remotes, voice assistants, headphones and phones, and on a lock screen.
class AndroidControls implements MediaControls {
  AndroidControls({required this.showsQueue}) {
    _channel.setMethodCallHandler((call) async => _ask(call.method, call.arguments));
  }

  static const _channel = MethodChannel('client/controls');

  /// On a phone, and so in a car. The remote of a TV shows nothing of it.
  @override
  final bool showsQueue;

  /// A TV is where others play, and not what steers them.
  @override
  bool get showsOthers => showsQueue;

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
    'awaitsServer': playing.awaitsServer,
    if (playing.isFavorite case final bool isOn)
      'favorite': {'isOn': isOn, 'label': t(isOn ? 'favorite_remove' : 'favorite_add')},
    if (playing.isShuffled case final bool isOn)
      'shuffle': {'isOn': isOn, 'label': t(isOn ? 'shuffle_on' : 'shuffle_off')},
    if (showsQueue) ..._describeRest(playing, before: before),
  };

  /// The queue goes over only when it is another one, like the title.
  Map<String, Object?> _describeRest(NowPlaying playing, {required NowPlaying? before}) => {
    'awaitsSound': playing.awaitsSound,
    'isElsewhere': playing.isElsewhere,
    if (playing.loudness case (:final level, :final isMuted)) 'loudness': {'level': level, 'isMuted': isMuted},
    if (playing.repeat case final RepeatMode mode) 'repeat': {'mode': mode.value, 'label': _nameRepeat(mode)},
    if (!playing.title.isVideo && playing.speeds.length > 1)
      'spoken': {
        'back': t('skip_back'),
        'forward': t('skip_forward'),
        'speed': '${t('speed')} ${describeSpeed(playing.speed)}',
      },
    if (!identical(playing.queue, before?.queue)) 'queue': [...playing.queue.map(_describeQueued)],
  };

  static String _nameRepeat(RepeatMode mode) => t(switch (mode) {
    RepeatMode.repeatAll => 'repeat_all',
    RepeatMode.repeatOne => 'repeat_song',
    _ => 'repeat_off',
  });

  static Map<String, Object?> _describeQueued(QueuedTitle title) => {
    'id': title.id,
    'name': title.name,
    'detail': title.detail,
    'length': title.length?.inMilliseconds,
    'picture': namePicture(title.picture),
  };

  Map<String, Object?> _describeTitle(PlayingTitle title) => {
    'id': title.id,
    'isVideo': title.isVideo,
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
      'faster' => ControlSpeed(shown.speeds[(shown.speeds.indexOf(shown.speed) + 1) % shown.speeds.length]),
      'earlier' => ControlSkip(-bookSkip),
      'later' => const ControlSkip(bookSkip),
      'entry' => ControlEntry(how! as String),
      'volume' => ControlVolume((how! as int) / PlaybackVolume.highest),
      'louder' => const ControlVolumeStep(isLouder: true),
      'quieter' => const ControlVolumeStep(isLouder: false),
      'mute' => ControlMute(isMuted: how! as bool),
      _ => ControlPress(ControlButton.values.byName(what)),
    });
  }
}
