import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../constants.dart';
import '../scope.dart';
import '../screens/player_screen.dart';

/// Keeps the player going wherever someone is in the app, and brings up the video
/// screen whenever a video starts, whoever started it.
class PlayerHost extends StatefulWidget {
  const PlayerHost({super.key, required this.navigator, required this.child});

  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<PlayerHost> createState() => _PlayerHostState();
}

class _PlayerHostState extends State<PlayerHost> with WidgetsBindingObserver {
  late final QueuePlayer _player = SessionScope.of(context).player;
  late final void Function() _stop;
  Timer? _ticker;
  Route<void>? _video;

  @override
  void initState() {
    super.initState();
    _stop = _player.state.listen((_) => _follow());
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _ticker?.cancel();
    unawaited(_player.stop());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      unawaited(_player.suspend());
    }
    if (state == AppLifecycleState.resumed) {
      _player.resume();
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
    final route = _video = screenRoute<void>(const PlayerScreen());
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
