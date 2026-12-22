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
  late final void Function() _stop;
  late final StreamSubscription<ServerEvent> _changes;
  Timer? _ticker;
  Timer? _refresh;
  Route<void>? _video;

  @override
  void initState() {
    super.initState();
    _stop = _player.state.listen((_) => _follow());
    _changes = _session.events.all.listen(_onEvent);
    _session.events.open();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    unawaited(_changes.cancel());
    unawaited(_session.events.close());
    _ticker?.cancel();
    _refresh?.cancel();
    unawaited(_player.stop());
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
      unawaited(_session.events.close());
    }
    if (state == AppLifecycleState.resumed) {
      _player.resume();
      _session.events.open();
    }
  }

  /// Something was added, or watched on another device. These come in bursts, so wait for the end.
  void _onEvent(ServerEvent event) {
    if (event.type == SessionMessageType.libraryChanged || event.type == SessionMessageType.userDataChanged) {
      _refresh?.cancel();
      _refresh = Timer(refreshDelay, _session.library.markChanged);
    }
  }

  void _follow() {
    if (_player.isIdle) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(playbackTick, (_) => unawaited(_player.tick()));
    }

    final needsScreen = !_player.isIdle && _player.state.value.item?.mediaType != MediaType.audio;
    if (needsScreen && _video == null) {
      _show();
    } else if (!needsScreen && _video != null) {
      _hide();
    }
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
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
