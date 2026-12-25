import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'constants.dart';
import 'platform/platform.dart';
import 'scope.dart';

/// Keeps going what belongs to whoever is watching, wherever they are in the app and also without a page of it: what
/// plays, the line to the server, and what others ask for from there.
class SessionKeeper {
  SessionKeeper(this._session, {required Services services, required bool Function() isSeen})
    : _services = services,
      _isSeen = isSeen,
      // Now rather than when a page asks for it, because it has to hear of the first song already.
      _music = _session.music;

  final Session _session;
  final Services _services;

  /// Whether anybody can see a page of this session, or of what it plays.
  final bool Function() _isSeen;
  late final QueuePlayer _player = _session.player;
  final MusicPlayer _music;
  late final List<void Function()> _stops;
  Timer? _ticker;
  Timer? _refresh;
  Timer? _patience;
  bool _hadVideo = false;

  /// Set while what plays has the screen on: a picture that moves or is about to, or music where that needs it.
  ({bool isVideo, void Function() end})? _awake;

  /// Whether nobody here needs the line to the server any longer.
  bool _isLeaving = false;
  bool _isAsleep = false;

  /// Whether the picture of a video that waits is still to come back. A computer that wakes up shows the app sooner than
  /// it finds its network.
  bool _isWaking = false;

  /// What happened on the server and is not on screen yet.
  LibraryChange? _pending;

  ClientPlatform get _platform => _services.platform;

  void start() {
    unawaited(_session.loadProfile());
    _followCar();
    _stops = [
      _player.state.listen((_) {
        _keepUnseen();
        _follow();
      }),
      _player.playback.state.listen((_) {
        _keepUnseen();
        _stayAwake();
      }),
      _player.playback.interruption.listen((_) => _waitForMusic()),
      if (_showsOthers) ...[
        _session.devices.followCurrent(_onOther),
        _session.devices.coming.listen((_) => _onOther()),
      ],
      if (_platform.car?.state case final Observable<CarState> car) car.listen(_onCar),
      _session.events.gaps.listen((_) => _onChange(const LibraryChange.anything())),
      _session.events.isConnected.listen((isConnected) => isConnected ? _onConnected() : null),
      _session.events.all.listen(_onEvent).cancel,
      _session.changes.stream.listen(_onChange).cancel,
    ];
    _session.events.open();
    _session.controls?.start();
    if (_platform.systemPlayer != null) {
      _session.memory.follow(_player);
    }
    if (_session.comeback case final Comeback comeback) {
      unawaited(_platform.isComingBack! ? comeback.startAgain() : comeback.forget());
    }
    _session.notices.start();
    _session.commands.start();
    _session.syncPlay.start();
    _session.devices.start();
    _comeBackToCast();
  }

  /// To what this person left playing on a Chromecast. It costs nothing when there is none.
  void _comeBackToCast() => _isSeen() ? unawaited(_session.devices.rejoinCast()) : null;

  /// This person is no longer the one here.
  void end() {
    for (final stop in _stops) {
      stop();
    }
    _session.devices.stop();
    _session.syncPlay.stop();
    _session.commands.stop();
    _session.notices.stop();
    _rest();
    _ticker?.cancel();
    _refresh?.cancel();
    _patience?.cancel();
    _session.controls?.stop();
    unawaited(_hangUp(_player.close()));
    unawaited(_session.theme.stop());
  }

  bool get _showsOthers => _platform.mediaControls?.showsOthers ?? false;

  /// What another device has on while the controls of this one show that. They are of use only for as long as they are
  /// right, so the line to it stays, out of sight as well.
  RemotePlayer? get _other => _showsOthers ? _session.devices.playing : null;

  /// The same, or what is on its way to one.
  bool get _hasOther => _other != null || _showsOthers && _session.devices.comingItem != null;

  bool get _goesOn => switch (_platform.whileHidden) {
    WhileHidden.nothing => false,
    WhileHidden.music => !_player.isIdle && !_player.hasVideo || _hasOther,
    WhileHidden.everything => true,
  };

  /// Nobody can see the app any longer.
  void hide() {
    _session.devices.hide(isShown: _hasOther);
    if (_platform.whileHidden != WhileHidden.everything) {
      _player.leave();
    }
    if (!_goesOn) {
      unawaited(suspend());
    } else if (_platform.whileHidden == WhileHidden.music && _player.hasVideo) {
      // It is on its way to another device, and goes on there or not at all.
      unawaited(_player.suspend());
    }
    _waitForMusic();
  }

  /// The device goes to sleep. Completes when the server knows.
  Future<void> sleep() {
    _isAsleep = true;
    _isWaking = false;
    return suspend();
  }

  /// The device has the player back, so from out there nothing could go on. Completes when the server knows.
  Future<void> suspend() async {
    // First, because the player tells of every step on the way.
    _isLeaving = true;
    _session.controls?.stop();
    final suspended = [
      _hangUp(_player.suspend()),
      _session.theme.stop(),
      _session.devices.rest(),
      ?_session.comeback?.leave(),
    ].wait;
    _follow();
    await suspended;
  }

  /// Someone sees what is here again.
  void show() {
    if (_session.isOver) {
      return;
    }

    _isAsleep = false;
    _resume();
    _comeBackToCast();
    _followCar();
    unawaited(_session.comeback?.comeBack());
  }

  /// Nobody wants the rest of a film from the phone in their pocket or in its holder. Music goes on as it does without a page.
  void _onCar(CarState state) {
    if (state == CarState.gone && (_player.hasVideo || (_player.state.value.item?.isSoundAlone ?? false))) {
      unawaited(_player.pause());
    }
    _followCar();
  }

  /// In a car there is only a picture while that is known to be parked, and else the sound of everything. The picture comes back
  /// once somebody looks at the app, and in [CarState.still] once they ask for it.
  void _followCar() {
    switch (_platform.car?.state.value) {
      case CarState.unknown || CarState.driving || CarState.moving || CarState.still:
        _player.hidePicture();
      case _ when !_isSeen():
        break;
      case null || CarState.away || CarState.gone || CarState.parked:
        _player.showPicture();
    }
  }

  /// The device has slept. Out of sight there is only something to do where something goes on.
  void wake() {
    _isAsleep = false;
    if (_session.isOver || !(_isSeen() || _goesOn)) {
      return;
    }

    _isWaking = true;
    _resume();
    unawaited(_session.comeback?.forget());
  }

  void _onConnected() {
    if (_isWaking) {
      _isWaking = false;
      unawaited(_player.showAgain());
    }
  }

  void _resume() {
    _isLeaving = false;
    _waitForMusic();
    _player.resume(isSeen: _isSeen());
    _follow();
    _session.controls?.start();
    _session.events.open();
    _session.devices.wake();
    // Also after a sleep in sight, when nobody had to come back.
    _isSeen() ? _session.devices.show() : null;
  }

  /// Something may be asked for while nobody sees the app, or while it asks who is there. Music has all it needs back
  /// then. A video waits until someone looks, also one that comes after music.
  void _keepUnseen() {
    _waitForMusic();
    if (_isSeen() || _isAsleep || !_player.isMoving || _session.isOver) {
      return;
    }

    if (_goesOn) {
      return _isLeaving ? _resume() : null;
    }

    if (!_isLeaving) {
      unawaited(suspend());
    } else if (_player.state.value.phase == QueuePhase.open) {
      // Someone pressed play. What is not open yet waits by itself.
      unawaited(_player.suspend());
    }
  }

  /// Something changed on the other device, or on the way to it. With nothing on there any more, nobody out there needs a
  /// line to it.
  void _onOther() {
    _waitForMusic();
    if (!_isSeen() && !_isLeaving && !_goesOn) {
      unawaited(suspend());
    }
  }

  /// Nobody is waited for forever who has paused their music and gone. Where the device has a way to bring it back, that
  /// also works once the app has let go of everything. The end of a call is waited for, because only a player that is
  /// open hears of it.
  void _waitForMusic() {
    final isWaiting =
        _platform.systemPlayer != null &&
        !_isSeen() &&
        !_isLeaving &&
        !_player.isMoving &&
        !(_other?.isPlaying ?? false) &&
        !_player.playback.isBrieflyInterrupted;
    if (!isWaiting) {
      _patience?.cancel();
      _patience = null;
    } else {
      _patience ??= Timer(unseenPauseLimit, () {
        _patience = null;
        unawaited(suspend());
      });
    }
  }

  /// The server counts someone who hangs up before the last report as two viewers of a channel. With them it takes
  /// away the stream that a recording needs.
  Future<void> _hangUp(Future<void> stop) async {
    _isLeaving = true;
    await _session.untilReported(stop);
    if (!_isLeaving && !_isWaking) {
      return;
    }

    final closed = _session.events.close();
    // Someone woke the computer before the server had heard of its sleep. Only a new line says when it can be reached.
    if (!_isLeaving) {
      _session.events.open();
    }
    await closed;
  }

  /// Something was added, or watched on another device.
  void _onEvent(ServerEvent event) {
    final change = switch (event.type) {
      SessionMessageType.libraryChanged => LibraryChange.fromContent(event.data),
      SessionMessageType.userDataChanged when !_music.isOwnEcho(event) => LibraryChange.fromMarks(event.data),
      _ => null,
    };
    if (change != null) {
      _remember(change);
      _refreshSoon();
    }
  }

  /// Changes come in bursts, so wait for the end.
  void _refreshSoon() {
    _refresh?.cancel();
    _refresh = Timer(refreshDelay, _refreshNow);
  }

  void _onChange(LibraryChange change) {
    _remember(change);
    _refreshNow();
  }

  void _remember(LibraryChange change) => _pending = switch (_pending) {
    final LibraryChange pending => pending + change,
    null => change,
  };

  /// Behind a video nobody sees it, so it waits until the video is over.
  void _refreshNow() {
    final change = _pending;
    if (change == null || _player.hasVideo) {
      return;
    }

    _pending = null;
    _session.library.markChanged(change);
  }

  void _follow() {
    if (_player.isIdle || _isLeaving) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(playbackTick, (_) => unawaited(_player.tick()));
    }

    if (_hadVideo && !_player.hasVideo) {
      // The server is about to hear where the video stopped, which changes the same lists once more.
      _refreshSoon();
    }
    _hadVideo = _player.hasVideo;
    _stayAwake();
  }

  /// A paused film does not hold the screensaver back, because that is when a picture burns in. Nor does one that waits
  /// to be seen.
  void _stayAwake() {
    final isVideo = _player.hasVideo;
    if (_isLeaving || !_player.isMoving || !(isVideo || _platform.screensaverHidesApp)) {
      return _rest();
    }

    final before = _awake;
    if (before?.isVideo == isVideo) {
      return;
    }

    // Where the device may not protect the screen, this app has to, also for those who want no screensaver.
    final end = isVideo ? _services.idle.stayAwake() : _services.idle.protect(musicRestDelay);
    final endScreen = _services.screen.keepOn();
    _awake = (
      isVideo: isVideo,
      end: () {
        end();
        endScreen();
      },
    );
    before?.end();
  }

  void _rest() {
    if (_awake case (isVideo: _, :final end)) {
      _awake = null;
      end();
    }
  }
}
