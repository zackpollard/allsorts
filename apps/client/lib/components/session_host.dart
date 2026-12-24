import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../constants.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../platform/platform.dart';
import '../scope.dart';
import '../screens/music/now_playing_screen.dart';
import '../screens/player_screen.dart';
import 'sight_listener.dart';
import 'toasts.dart';
import 'volume.dart';

/// Keeps the player and the line to the server going wherever someone is in the app, and brings up the video
/// screen whenever a video starts, whoever started it.
class SessionHost extends StatefulWidget {
  const SessionHost({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  /// Brings up what music is playing.
  static void showMusic(BuildContext context) => context.findAncestorStateOfType<_SessionHostState>()!._showMusic();

  @override
  State<SessionHost> createState() => _SessionHostState();
}

class _SessionHostState extends State<SessionHost> {
  late final QueuePlayer _player = _session.player;
  late final Session _session = SessionScope.of(context);
  late final Services _services = ServicesScope.of(context);
  late final IdleWatch _idle = _services.idle;
  late final ClientPlatform _platform = _services.platform;
  late final MusicPlayer _music = _session.music;
  late final List<void Function()> _stops;
  late final SightListener _sight;
  Timer? _ticker;
  Timer? _refresh;
  Route<void>? _video;

  /// Whether the window fills the screen because of [_video].
  bool _isFilled = false;
  Route<void>? _listening;

  /// Set while what plays has the screen on: a picture that moves or is about to, or music where that needs it.
  ({bool isVideo, void Function() end})? _awake;

  /// Whether nobody here needs the line to the server any longer.
  bool _isLeaving = false;

  bool _isWarned = false;

  /// What happened on the server and is not on screen yet.
  LibraryChange? _pending;

  @override
  void initState() {
    super.initState();
    _stops = [
      _player.state.listen((_) => _follow()),
      _player.playback.state.listen((_) => _stayAwake()),
      _player.offer.listen(_onOffer),
      if (_platform.hasSoundOutput case final Observable<bool> output)
        output.listen((hasOne) => hasOne ? null : _services.toasts.show(newSilenceToast())),
      if (_platform.fullScreen case final FullScreen screen)
        screen.isOn.listen((isOn) => _isFilled = isOn && _video != null),
      if (_platform.sleep case final SleepWatch sleep) sleep.listen(onSleep: _suspend, onWake: _onWake),
      _session.events.gaps.listen((_) => _onChange(const LibraryChange.anything())),
      _music.starts.listen((_) => _onMusicStart()),
      _music.song.listen((song) => song == null ? _hideMusic() : null),
      _music.notices.listen(_onNotice).cancel,
      _session.events.all.listen(_onEvent).cancel,
      _session.changes.stream.listen(_onChange).cancel,
      _services.accounts.active.listen((_) => _onPerson()),
    ];
    _session.events.open();
    _session.controls?.start();
    if (_session.comeback case final Comeback comeback) {
      unawaited(_platform.isComingBack! ? comeback.startAgain() : comeback.forget());
    }
    _sight = SightListener(_platform, onHide: _onHide, onShow: _onShow);
  }

  @override
  void dispose() {
    _sight.dispose();
    for (final stop in _stops) {
      stop();
    }
    _rest();
    _endFullScreen();
    _ticker?.cancel();
    _refresh?.cancel();
    _end();
    super.dispose();
  }

  /// This goes away with the next picture. Out of sight none is drawn, and what plays must not outstay its owner.
  void _onPerson() {
    if (_session.isOver && !SchedulerBinding.instance.framesEnabled) {
      _end();
    }
  }

  void _end() {
    _session.controls?.stop();
    unawaited(_hangUp(_player.close()));
    unawaited(_session.theme.stop());
  }

  /// A new navigator starts without the screens for what plays.
  @override
  void didUpdateWidget(SessionHost old) {
    super.didUpdateWidget(old);
    if (old.navigator != widget.navigator) {
      _video = _listening = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _follow() : null);
    }
  }

  bool get _goesOn => switch (_platform.whileHidden) {
    WhileHidden.nothing => false,
    WhileHidden.music => !_player.isIdle && !_player.hasVideo,
    WhileHidden.everything => true,
  };

  void _onHide() {
    if (!_goesOn) {
      unawaited(_suspend());
    }
  }

  /// The device has the player back, or sleeps, so from out there nothing could go on. Completes when the server knows.
  Future<void> _suspend() async {
    _session.controls?.stop();
    final suspended = [_hangUp(_player.suspend()), _session.theme.stop(), ?_session.comeback?.leave()].wait;
    _follow();
    await suspended;
  }

  void _onShow() {
    if (_session.isOver) {
      return;
    }

    _isLeaving = false;
    _player.resume();
    _follow();
    unawaited(_session.comeback?.comeBack());
    _session.controls?.start();
    _session.events.open();
  }

  /// Without its window, a computer that wakes up has only music to go on with.
  void _onWake() {
    if (_sight.isInSight || _goesOn) {
      _onShow();
    }
  }

  /// The server counts someone who hangs up before the last report as two viewers of a channel. With them it takes
  /// away the stream that a recording needs.
  Future<void> _hangUp(Future<void> stop) async {
    _isLeaving = true;
    await _session.untilReported(stop);
    if (_isLeaving) {
      await _session.events.close();
    }
  }

  /// Something was added, or watched on another device.
  void _onEvent(ServerEvent event) => switch (event.type) {
    SessionMessageType.libraryChanged => _refreshSoon(LibraryChange.fromContent(event.data)),
    SessionMessageType.userDataChanged when !_music.isOwnEcho(event) => _refreshSoon(
      LibraryChange.fromMarks(event.data),
    ),
    _ => null,
  };

  /// Changes come in bursts, so wait for the end.
  void _refreshSoon(LibraryChange change) {
    _remember(change);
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
    if (change == null || _video != null) {
      return;
    }

    _pending = null;
    _session.library.markChanged(change);
  }

  /// The server is about to hear where the video stopped, which changes the same lists once more.
  void _refreshAfterVideo() {
    _video = null;
    _endFullScreen();
    _refresh?.cancel();
    _refresh = Timer(refreshDelay, _refreshNow);
  }

  /// What filled the screen before the video still does after it.
  void _endFullScreen() {
    if (_isFilled) {
      _isFilled = false;
      unawaited(_platform.fullScreen!.set(isOn: false));
    }
  }

  void _follow() {
    if (_player.isIdle || _isLeaving) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(playbackTick, (_) => unawaited(_player.tick()));
    }

    if (_player.hasVideo && _video == null) {
      _show();
    } else if (!_player.hasVideo && _video != null) {
      _hide();
    }
    _stayAwake();
  }

  /// A paused film does not hold the screensaver back, because that is when a picture burns in.
  void _stayAwake() {
    final isVideo = _player.hasVideo;
    if (!_player.isMoving || !(isVideo || _platform.screensaverEndsMusic)) {
      return _rest();
    }

    final before = _awake;
    if (before?.isVideo == isVideo) {
      return;
    }

    // Where the device may not protect the screen, this app has to, also for those who want no screensaver.
    _awake = (isVideo: isVideo, end: isVideo ? _idle.stayAwake() : _idle.protect(musicRestDelay));
    before?.end();
    if (before == null) {
      unawaited(_platform.keepScreenOn(isOn: true));
    }
  }

  void _rest() {
    if (_awake case (isVideo: _, :final end)) {
      _awake = null;
      end();
      unawaited(_platform.keepScreenOn(isOn: false));
    }
  }

  void _show() {
    // Time runs from left to right in every language.
    final route = _video = screenRoute<void>(
      const Directionality(textDirection: TextDirection.ltr, child: PlayerScreen()),
      hasCorner: false,
    );
    unawaited(
      widget.navigator.currentState!.push(route).then((_) {
        // Someone left the screen, rather than the video being over.
        if (_video == route) {
          _refreshAfterVideo();
          unawaited(_player.stop());
        }
      }),
    );
  }

  /// Also takes away a menu that is still open over the video.
  void _hide() {
    final route = _video!;
    _refreshAfterVideo();
    if (route.isActive) {
      widget.navigator.currentState!
        ..popUntil((other) => other == route)
        ..pop();
    }
  }

  /// A video that was on has to be out of the way first.
  void _onMusicStart() {
    _follow();
    _showMusic();
  }

  /// There is only ever one such screen, so an open one is gone back to.
  void _showMusic() {
    final navigator = widget.navigator.currentState!;
    if (_listening case final Route<void> open) {
      return navigator.popUntil((route) => route == open);
    }

    final route = _listening = screenRoute<void>(const NowPlayingScreen(), hasCorner: false);
    unawaited(navigator.push(route).then((_) => _listening = _listening == route ? null : _listening));
  }

  /// There may be other screens in front of it by now, which stay.
  void _hideMusic() {
    final route = _listening;
    _listening = null;
    if (route == null || !route.isActive) {
      return;
    }

    final navigator = widget.navigator.currentState!;
    route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
  }

  /// The screens for what plays ask about the sleep timer themselves. Anywhere else it is only said, once.
  void _onOffer(Offer? offer) {
    final isWarning = offer is SleepOffer;
    if (isWarning && !_isWarned && !_player.hasVideo && !(_listening?.isCurrent ?? false)) {
      final time = formatClock(Duration(seconds: offer.secondsLeft));
      _services.toasts.show(
        Toast(t('sleep_ends', {'time': time}), title: t('sleep_timer'), icon: AppIcons.sleep, duration: offerTimeout),
      );
    }
    _isWarned = isWarning;
  }

  void _onNotice(MusicNotice notice) {
    final toast = switch (notice) {
      MusicNotice.queued => Toast(t('notice_queued')),
      MusicNotice.playsNext => Toast(t('notice_plays_next')),
      MusicNotice.nothingToPlay => Toast(t('nothing_to_play')),
      MusicNotice.failed => Toast(t('error_unexpected')),
      // The screen for music says so by itself.
      MusicNotice.stopped when _listening?.isCurrent ?? false => null,
      MusicNotice.stopped => Toast(
        describeMusicFailure(_session),
        title: _music.song.value?.name,
        icon: AppIcons.error,
        subject: 'music',
      ),
    };
    if (toast != null) {
      _services.toasts.show(toast);
    }
  }

  /// The keys for playing work wherever someone is. The video screen takes them before they get here, except while
  /// something is in front of the video.
  bool _onPress(RemotePress press) {
    final canCallOff = _music.isFetching.value && press.key == RemoteKey.stop;
    if (_player.isIdle && !canCallOff) {
      return false;
    }

    if (_onVolume(press)) {
      return true;
    }

    final action = switch (press.key) {
      RemoteKey.playPause => _player.togglePause,
      RemoteKey.play => _player.unpause,
      RemoteKey.pause => _player.pause,
      RemoteKey.stop => _player.stop,
      RemoteKey.next => _player.next,
      RemoteKey.previous => _player.previous,
      RemoteKey.forward when !_player.hasVideo => () => _player.seekBy(_session.profile.skipForwardLength),
      RemoteKey.rewind when !_player.hasVideo => () => _player.seekBy(-_session.profile.skipBackLength),
      _ => null,
    };
    if (action == null) {
      return false;
    }

    if (!press.isRepeat) {
      unawaited(action());
    }
    return true;
  }

  bool _onVolume(RemotePress press) {
    final services = ServicesScope.of(context);
    switch (press.key) {
      // A TV has keys of its own for this, which the app never sees.
      case RemoteKey.louder when _platform.isAtDesk:
        turnVolume(services, _player, steps: 1);
      case RemoteKey.quieter when _platform.isAtDesk:
        turnVolume(services, _player, steps: -1);
      case RemoteKey.mute when !press.isRepeat:
        toggleMute(services, _player);
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) =>
      RemoteArea(canFocus: false, takesLetters: true, onPress: _onPress, child: widget.child);
}
