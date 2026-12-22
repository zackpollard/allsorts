import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../constants.dart';
import '../scope.dart';
import '../screens/player_screen.dart';

/// Keeps the player and the line to the server going wherever someone is in the app, and brings up the video
/// screen whenever a video starts, whoever started it.
class SessionHost extends StatefulWidget {
  const SessionHost({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<SessionHost> createState() => _SessionHostState();
}

class _SessionHostState extends State<SessionHost> with WidgetsBindingObserver {
  late final QueuePlayer _player = _session.player;
  late final Session _session = SessionScope.of(context);
  late final IdleWatch _idle = ServicesScope.of(context).idle;
  late final List<void Function()> _stops;
  late final StreamSubscription<ServerEvent> _changes;
  Timer? _ticker;
  Timer? _refresh;
  Route<void>? _video;

  /// Set while the picture moves, or is about to.
  void Function()? _awake;

  /// What happened on the server and is not on screen yet.
  LibraryChange? _pending;

  @override
  void initState() {
    super.initState();
    _stops = [
      _player.state.listen((_) => _follow()),
      _player.playback.state.listen((_) => _stayAwake()),
      _session.events.gaps.listen((_) => _refreshSoon(const LibraryChange.anything())),
    ];
    _changes = _session.events.all.listen(_onEvent);
    _session.events.open();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final stop in _stops) {
      stop();
    }
    _awake?.call();
    unawaited(_changes.cancel());
    unawaited(_session.events.close());
    _ticker?.cancel();
    _refresh?.cancel();
    unawaited(_player.stop());
    unawaited(_session.theme.stop());
    super.dispose();
  }

  /// A new navigator starts without the video screen.
  @override
  void didUpdateWidget(SessionHost old) {
    super.didUpdateWidget(old);
    if (old.navigator != widget.navigator) {
      _video = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _follow() : null);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      unawaited(_player.suspend());
      unawaited(_session.theme.stop());
      unawaited(_session.events.close());
    }
    if (state == AppLifecycleState.resumed) {
      _player.resume();
      _session.events.open();
    }
  }

  /// Something was added, or watched on another device.
  void _onEvent(ServerEvent event) => switch (event.type) {
    SessionMessageType.libraryChanged => _refreshSoon(LibraryChange.fromContent(event.data)),
    SessionMessageType.userDataChanged => _refreshSoon(LibraryChange.fromMarks(event.data)),
    _ => null,
  };

  /// Changes come in bursts, so wait for the end.
  void _refreshSoon(LibraryChange change) {
    _pending = switch (_pending) {
      final LibraryChange pending => pending + change,
      null => change,
    };
    _refresh?.cancel();
    _refresh = Timer(refreshDelay, _refreshNow);
  }

  /// Behind a video nobody sees it, so it waits until the video is over.
  void _refreshNow() {
    final change = _pending;
    if (change == null || _video != null) {
      return;
    }

    _pending = null;
    _session.library.markChanged(change);
  }

  void _follow() {
    if (_player.isIdle) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(playbackTick, (_) => unawaited(_player.tick()));
    }

    if (_isVideo && _video == null) {
      _show();
    } else if (!_isVideo && _video != null) {
      _hide();
    }
    _stayAwake();
  }

  bool get _isVideo => !_player.isIdle && _player.state.value.item?.mediaType != MediaType.audio;

  /// A paused film does not hold the screensaver back, because that is when a picture burns in.
  void _stayAwake() {
    final isMoving = switch ((_player.state.value.phase, _player.playback.state.value.phase)) {
      (QueuePhase.loading, _) => true,
      (QueuePhase.open, PlaybackPhase.loading || PlaybackPhase.playing) => true,
      _ => false,
    };
    if (isMoving && _isVideo) {
      _awake ??= _idle.stayAwake();
      return;
    }

    _awake?.call();
    _awake = null;
  }

  void _show() {
    // Time runs from left to right in every language.
    final route = _video = screenRoute<void>(
      const Directionality(textDirection: TextDirection.ltr, child: PlayerScreen()),
    );
    unawaited(
      widget.navigator.currentState!.push(route).then((_) {
        // Someone left the screen, rather than the video being over.
        if (_video == route) {
          _video = null;
          unawaited(_player.stop());
          _refreshNow();
        }
      }),
    );
  }

  /// Also takes away a menu that is still open over the video.
  void _hide() {
    final route = _video!;
    _video = null;
    if (route.isActive) {
      widget.navigator.currentState!
        ..popUntil((other) => other == route)
        ..pop();
    }
    _refreshNow();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
