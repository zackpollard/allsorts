import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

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
import 'page_change.dart';
import 'toasts.dart';
import 'volume.dart';

/// Brings up the screens for what plays wherever someone is in the app, whoever started it, and has the keys for playing
/// work there. The playing itself needs no page, see `SessionKeeper`.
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
  late final ClientPlatform _platform = _services.platform;
  late final MusicPlayer _music = _session.music;
  late final List<void Function()> _stops;
  Route<void>? _video;

  /// Whether the window fills the screen because of [_video].
  bool _isFilled = false;
  Route<void>? _listening;

  bool _isWarned = false;

  @override
  void initState() {
    super.initState();
    _stops = [
      _player.state.listen((_) => _follow()),
      _player.offer.listen(_onOffer),
      if (_platform.hasSoundOutput case final Observable<bool> output)
        output.listen((hasOne) => hasOne ? null : _services.toasts.show(newSilenceToast())),
      if (_platform.fullScreen case final FullScreen screen)
        screen.isOn.listen((isOn) => _isFilled = isOn && _video != null),
      // The video waits behind a closed window, which comes back as large as it was before it.
      if (_platform.hasWindow case final Observable<bool> window)
        window.listen((hasOne) => hasOne ? null : _endFullScreen()),
      _music.starts.listen((_) => _onMusicStart()),
      _music.song.listen((song) => song == null ? _hideMusic() : null),
      _music.notices.listen(_onNotice).cancel,
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _showPlaying() : null);
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _endFullScreen();
    super.dispose();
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

  /// Something may have begun before there was a page, or go on since the last one.
  void _showPlaying() {
    _follow();
    if (_music.song.value != null) {
      _showMusic();
    }
  }

  void _onVideoGone() {
    _video = null;
    _endFullScreen();
    // The page itself only goes once somebody sees the app again.
    if (_platform.smallWindow case final SmallWindow window when window.isOn.value && !window.takesApp) {
      unawaited(window.leave());
    }
  }

  /// What filled the screen before the video still does after it.
  void _endFullScreen() {
    if (_isFilled) {
      _isFilled = false;
      unawaited(_platform.fullScreen!.set(isOn: false));
    }
  }

  void _follow() {
    if (_player.hasVideo && _video == null) {
      _show();
    } else if (!_player.hasVideo && _video != null) {
      _hide();
    }
  }

  void _show() {
    // Time runs from left to right in every language.
    final route = _video = screenRoute<void>(
      const PlayerScreen(),
      hasCorner: false,
      hasArrow: false,
      direction: TextDirection.ltr,
    );
    unawaited(
      widget.navigator.currentState!.push(route).then((_) {
        // Someone left the screen, rather than the video being over.
        if (_video == route) {
          _onVideoGone();
          unawaited(_player.stop());
        }
      }),
    );
  }

  /// Also takes away a menu that is still open over the video.
  void _hide() {
    final route = _video!;
    _onVideoGone();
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

    // Time runs from left to right in every language.
    final route = _listening = screenRoute<void>(
      NowPlayingScreen(song: _music.song.value!),
      hasCorner: false,
      way: PageWay.below,
      direction: TextDirection.ltr,
    );
    unawaited(navigator.push(route).then((_) => _listening = _listening == route ? null : _listening));
  }

  /// There may be other screens in front of it by now, which stay. A video that comes instead covers it first.
  void _hideMusic() {
    _follow();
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
  /// something is in front of the video. With another device chosen, they are for what that plays.
  bool _onPress(RemotePress press) {
    final canCallOff = _music.isFetching.value && press.key == RemoteKey.stop;
    final other = _player.isIdle ? _session.devices.playing : null;
    if (_player.isIdle && other == null && !canCallOff) {
      return false;
    }

    if (other == null && _onVolume(press)) {
      return true;
    }

    final request = switch (press.key) {
      RemoteKey.playPause => const ControlPress(ControlButton.playPause),
      RemoteKey.play => const ControlPress(ControlButton.play),
      RemoteKey.pause => const ControlPress(ControlButton.pause),
      RemoteKey.stop => const ControlPress(ControlButton.stop),
      RemoteKey.next => const ControlPress(ControlButton.next),
      RemoteKey.previous => const ControlPress(ControlButton.previous),
      RemoteKey.forward when !_player.hasVideo => ControlSkip(_session.profile.skipForwardLength),
      RemoteKey.rewind when !_player.hasVideo => ControlSkip(-_session.profile.skipBackLength),
      _ => null,
    };
    if (request == null) {
      return false;
    }

    if (!press.isRepeat) {
      unawaited(other == null || canCallOff ? _session.entrance.press(request) : other.answer(request));
    }
    return true;
  }

  bool _onVolume(RemotePress press) {
    final services = ServicesScope.of(context);
    switch (press.key) {
      // A TV has keys of its own for this, which the app never sees.
      case RemoteKey.louder when _platform.hasVolume:
        turnVolume(services, _player, steps: 1);
      case RemoteKey.quieter when _platform.hasVolume:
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
