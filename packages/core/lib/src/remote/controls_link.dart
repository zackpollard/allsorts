import 'dart:async';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../library/artwork.dart';
import '../library/item_facts.dart';
import '../music/music_facts.dart';
import '../observable.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/queue_player.dart';
import '../playback/viewing_settings.dart';
import '../ports.dart';
import 'entrance.dart';
import 'media_controls.dart';
import 'other_controls.dart';
import 'remote_devices.dart';
import 'remote_player.dart';

/// Keeps the [MediaControls] of the device in step with what plays here, and does what someone presses there. Where they
/// show that, the same goes for what plays on another device that was chosen here.
class ControlsLink {
  ControlsLink({
    required MediaControls controls,
    required QueuePlayer player,
    required Entrance entrance,
    required RemoteDevices devices,
    required Profile profile,
    required List<double> Function() findSpeeds,
    required Future<Uint8List> Function(Artwork artwork) loadPicture,
    required DateTime Function() now,
    required Logger logger,
  }) : _controls = controls,
       _player = player,
       _entrance = entrance,
       _devices = devices,
       _profile = profile,
       _findSpeeds = findSpeeds,
       _load = loadPicture,
       _now = now,
       _logger = logger;

  static const _oneSpeed = [1.0];

  final MediaControls _controls;
  final QueuePlayer _player;
  final Entrance _entrance;
  final RemoteDevices _devices;
  final Profile _profile;
  final List<double> Function() _findSpeeds;
  final Future<Uint8List> Function(Artwork artwork) _load;
  final DateTime Function() _now;
  final Logger _logger;

  List<void Function()> _stops = const [];
  bool _isDue = false;

  /// What the device knows, and since when.
  NowPlaying? _shown;
  late DateTime _shownAt;

  /// What the device was told of the queue, and the entries that this is about.
  List<QueuedTitle> _titles = const [];
  List<QueueEntry> _entries = const [];

  Artwork? _artwork;
  Uint8List? _picture;

  Playback get _playback => _player.playback;

  void start() {
    if (_stops.isNotEmpty) {
      return;
    }

    final requests = _controls.requests.listen(_obey);
    _stops = [
      () => unawaited(requests.cancel()),
      for (final change in <Observable<Object?>>[
        _player.state,
        _player.queue.state,
        _player.isUnnoted,
        _player.isDirected,
        _player.awaitsServer,
        _playback.state,
        _playback.isPaused,
        _playback.interruption,
        _playback.position,
        _playback.isSeeking,
        _playback.volume,
      ])
        change.listen((_) => _followSoon()),
      if (_controls.showsOthers) ...[
        _devices.followCurrent(_followSoon),
        for (final change in <Observable<Object?>>[_devices.coming, _devices.isPocketed])
          change.listen((_) => _followSoon()),
      ],
    ];
    _follow();
  }

  /// Leaves nothing behind on the device, and nothing can be asked from there.
  void stop() {
    for (final stop in _stops) {
      stop();
    }
    _stops = const [];
    _artwork = null;
    _picture = null;
    _follow();
  }

  /// One change often comes as several, one right after the other.
  void _followSoon() {
    if (!_isDue) {
      _isDue = true;
      scheduleMicrotask(_follow);
    }
  }

  void _follow() {
    _isDue = false;
    final playing = _stops.isEmpty ? null : _look();
    if (_isKnown(playing)) {
      return;
    }

    _shown = playing;
    _shownAt = _now();
    unawaited(_controls.show(playing));
  }

  bool _isKnown(NowPlaying? playing) {
    final shown = _shown;
    if (shown == null || playing == null) {
      return shown == playing;
    }

    final passed = shown.status == PlayingStatus.playing ? _now().difference(_shownAt) * shown.speed : Duration.zero;
    return playing.isLike(shown) && (playing.position - shown.position - passed).abs() < controlsTolerance;
  }

  /// The other device that these are for now. While one is chosen, nothing plays here.
  RemotePlayer? get _other => _controls.showsOthers ? _devices.playing : null;

  NowPlaying? _look() {
    if (_other case final RemotePlayer remote) {
      return _lookAt(remote);
    }

    if (_announce() case final NowPlaying announced) {
      return announced;
    }

    final item = _player.state.value.item;
    final queue = _player.queue.state.value;
    final entry = queue.current;
    if (_player.isIdle || item == null || entry == null) {
      return null;
    }

    final playing = _playback.state.value;
    final isOpen = _player.state.value.phase == QueuePhase.open && playing.item?.id == item.id;
    final hasSpeeds = _player.canSetSpeed && !item.isSong;
    return NowPlaying(
      title: _describe(
        item,
        id: entry.id,
        length: isOpen && !playing.isGrowing && playing.duration > Duration.zero ? playing.duration : null,
      ),
      status: _findStatus(isOpen: isOpen),
      position: isOpen ? _playback.position.value : Duration.zero,
      speed: isOpen ? _playback.pace : 1,
      speeds: hasSpeeds ? _findSpeeds() : _oneSpeed,
      hasNext: queue.after != null,
      // Going back to its start is what this does first in music. In a film it would only cost the place.
      hasPrevious: queue.before != null || item.isHeard,
      canSeek: isOpen && !_player.hasFailed && _player.canSeek,
      skipBack: _profile.skipBackLength,
      skipForward: _profile.skipForwardLength,
      volume: _playback.volume.value.factor,
      // Not [item], which nobody tells what was marked since.
      isFavorite: item.isSong ? entry.item.isFavorite : null,
      isShuffled: item.isSong ? queue.order == PlaybackOrder.shuffle : null,
      repeat: item.isSong ? queue.repeat : null,
      awaitsServer: _player.awaitsServer.value && !_playback.isPaused.value,
      awaitsSound: _playback.isBrieflyInterrupted,
      queue: _controls.showsQueue && item.isHeard && !_player.isUnnoted.value ? _describeQueue(queue) : const [],
    );
  }

  /// It says whose it is too, or somebody would look for the sound on this device.
  NowPlaying _lookAt(RemotePlayer remote) {
    final item = remote.item!;
    return NowPlaying(
      title: _describe(
        item,
        id: '${item.id} ${remote.queue.value.index}',
        length: remote.duration > Duration.zero ? remote.duration : null,
        device: remote.name,
      ),
      status: !remote.isPlaying
          ? PlayingStatus.paused
          : remote.isWaiting
          ? PlayingStatus.waiting
          : PlayingStatus.playing,
      position: remote.position,
      hasNext: remote.hasNext,
      hasPrevious: remote.hasPrevious,
      canSeek: remote.canSeek,
      skipBack: _profile.skipBackLength,
      skipForward: _profile.skipForwardLength,
      isShuffled: remote.isShuffled,
      repeat: remote.repeat,
      isElsewhere: true,
      loudness: remote.loudness,
    );
  }

  /// What is on its way to a device, once nobody sees the app. Whoever has nothing to show in that moment may be put to
  /// sleep, and is let show nothing later. Music that plays here until then has a place of its own.
  NowPlaying? _announce() {
    final item = _devices.isPocketed.value && (_player.isIdle || _player.hasVideo) ? _devices.comingItem : null;
    if (item == null) {
      return null;
    }

    return NowPlaying(
      title: _describe(item, id: '${item.id} 0', length: item.runtime, device: _devices.coming.value!.device.name),
      status: PlayingStatus.waiting,
      position: item.id == _player.state.value.item?.id ? _playback.position.value : Duration.zero,
      skipBack: _profile.skipBackLength,
      skipForward: _profile.skipForwardLength,
      isElsewhere: true,
    );
  }

  /// Anew only for other entries, of which there can be hundreds.
  List<QueuedTitle> _describeQueue(QueueState queue) {
    if (!queue.hasEntries(_entries)) {
      _entries = queue.entries;
      _titles = [
        for (final QueueEntry(:id, :item) in queue.entries)
          QueuedTitle(
            id: id,
            name: item.name ?? '',
            detail: _join([item.playedLine]),
            length: item.runTimeTicks?.ticks,
            picture: item.poster,
          ),
      ];
    }
    return _titles;
  }

  PlayingStatus _findStatus({required bool isOpen}) {
    final QueuePlayerState(:phase, :secondsLeft) = _player.state.value;
    final isPaused = phase == QueuePhase.upNext ? secondsLeft == null : _playback.isPaused.value || _player.hasFailed;
    if (isPaused) {
      return PlayingStatus.paused;
    }

    return isOpen && _playback.clock.pace > 0 ? PlayingStatus.playing : PlayingStatus.waiting;
  }

  /// What plays on another [device] has that before everything else.
  PlayingTitle _describe(BaseItemDto item, {required String id, required Duration? length, String? device}) {
    final isTold = !_player.isUnnoted.value;
    final title = PlayingTitle(
      id: id,
      isVideo: !item.isHeard,
      name: isTold ? item.name ?? '' : null,
      detail: isTold ? _join([device, item.playedLine]) : device,
      album: isTold && item.isHeard ? _join([item.album]) : null,
      picture: isTold ? _findPicture(item.poster) : null,
      length: length,
    );
    return title == _shown?.title ? _shown!.title : title;
  }

  String? _join(List<String?> facts) {
    final known = facts.nonNulls.where((fact) => fact.isNotEmpty);
    return known.isEmpty ? null : known.join(' · ');
  }

  /// Null until it is here. The songs of an album share one.
  Uint8List? _findPicture(Artwork? artwork) {
    if (artwork != _artwork) {
      _artwork = artwork;
      _picture = null;
      if (artwork != null) {
        unawaited(_loadPicture(artwork));
      }
    }
    return _picture;
  }

  Future<void> _loadPicture(Artwork artwork) async {
    try {
      final picture = await _load(artwork);
      if (artwork == _artwork) {
        _picture = picture;
        _followSoon();
      }
    } on Exception catch (error) {
      // What it says would name the server.
      _logger.debug('No picture for the media controls: ${error.runtimeType}');
    }
  }

  /// What was not offered is not done.
  void _obey(ControlRequest request) {
    final shown = _shown;
    if (shown == null) {
      return;
    }

    final isOffered = switch (request) {
      ControlPress(button: ControlButton.previous) => shown.hasPrevious,
      ControlPress(button: ControlButton.favorite) => shown.isFavorite != null,
      ControlPress(button: ControlButton.shuffle) => shown.isShuffled != null,
      ControlPress(button: ControlButton.repeat) => shown.repeat != null,
      ControlPress() => true,
      ControlSkip() || ControlSeek() => shown.canSeek,
      ControlSpeed() => shown.speeds.length > 1,
      ControlEntry(:final id) => shown.queue.any((title) => title.id == id),
      ControlVolume() || ControlVolumeStep() || ControlMute() => !shown.isElsewhere || shown.loudness != null,
    };
    if (isOffered && shown.isElsewhere) {
      unawaited(_other?.answer(request) ?? _callOff(request));
    } else if (isOffered) {
      unawaited(
        _entrance.press(request is ControlSpeed ? ControlSpeed(_findNearest(request.speed, shown.speeds)) : request),
      );
    }
  }

  /// What is only on its way there cannot do more than stay away.
  Future<void> _callOff(ControlRequest request) async => switch (request) {
    ControlPress(button: ControlButton.stop || ControlButton.pause || ControlButton.playPause) => _devices.release(),
    _ => null,
  };

  double _findNearest(double speed, List<double> speeds) =>
      speeds.reduce((a, b) => (a - speed).abs() <= (b - speed).abs() ? a : b);
}
