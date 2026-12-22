import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';
import '../screens/screensaver.dart';
import 'observe.dart';

/// Puts the screensaver over the app when nobody is there, and takes it away at the first press.
class ScreensaverHost extends StatefulWidget {
  const ScreensaverHost({super.key, required this.session, required this.child});

  /// Whose library the pictures come from. Null when nobody is signed in.
  final Session? session;
  final Widget child;

  @override
  State<ScreensaverHost> createState() => _ScreensaverHostState();
}

class _ScreensaverHostState extends State<ScreensaverHost> with WidgetsBindingObserver {
  /// These control what is playing without a look at the screen.
  static final _mediaKeys = {
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.mediaStop,
    LogicalKeyboardKey.mediaFastForward,
    LogicalKeyboardKey.mediaRewind,
    LogicalKeyboardKey.mediaTrackNext,
    LogicalKeyboardKey.mediaTrackPrevious,
  };

  late final Services _services = ServicesScope.of(context);
  late final IdleWatch _idle = _services.idle;
  late final List<void Function()> _stops;

  /// The key that ended the screensaver, until it is let go. The app beneath must not feel it.
  LogicalKeyboardKey? _waking;
  void Function()? _hidden;

  @override
  void initState() {
    super.initState();
    final preferences = _services.preferences;
    _stops = [
      preferences.screensaver.listen((_) => _idle.touch()),
      preferences.screensaverMinutes.listen((_) => _idle.touch()),
    ];
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
    _idle.touch();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    for (final stop in _stops) {
      stop();
    }
    _hidden?.call();
    _idle.stop();
    super.dispose();
  }

  /// Out of sight there is nothing to protect, and no reason to load pictures.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _hidden ??= _idle.stayAwake();
    }
    if (state == AppLifecycleState.resumed) {
      _hidden?.call();
      _hidden = null;
    }
  }

  bool get _hasSomethingOn => switch (widget.session) {
    final Session session => !session.isOver && !session.player.isIdle,
    null => false,
  };

  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) {
      final isWaking = event.logicalKey == _waking;
      if (event is KeyUpEvent && isWaking) {
        _waking = null;
      }
      return isWaking ? KeyEventResult.handled : KeyEventResult.ignored;
    }

    final hasWoken = _services.noticePress(widget.session);
    final isMeant = _mediaKeys.contains(event.logicalKey) && _hasSomethingOn;
    _waking = hasWoken && !isMeant ? event.logicalKey : null;
    return _waking == null ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _services.noticePress(widget.session),
    onPointerHover: (_) => _services.noticePress(widget.session),
    child: Observe(
      _idle.isIdle,
      builder: (context, isIdle) => Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: isIdle,
            child: TickerMode(enabled: !isIdle, child: widget.child),
          ),
          if (isIdle) Screensaver(session: widget.session),
        ],
      ),
    ),
  );
}
