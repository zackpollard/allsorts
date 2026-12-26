import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/desk_text.dart';
import '../platform/platform.dart';
import '../scope.dart';
import 'back.dart';
import 'tab_stops.dart';

/// Whether a key that goes down now belongs to a shortcut, and not to what has focus. With Alt, a key can also type
/// what is third on it.
bool isShortcut(KeyEvent event) {
  final keyboard = HardwareKeyboard.instance;
  if (keyboard.isAltPressed) {
    return (event.character ?? '').trim().isEmpty;
  }

  return keyboard.isControlPressed || keyboard.isMetaPressed;
}

/// What keys do on every page, unless what has focus uses them itself.
class ShortcutHost extends StatefulWidget {
  const ShortcutHost({
    super.key,
    required this.services,
    required this.session,
    required this.navigator,
    required this.child,
  });

  final Services services;

  /// Null while nobody is signed in.
  final Session? session;
  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<ShortcutHost> createState() => _ShortcutHostState();
}

class _ShortcutHostState extends State<ShortcutHost> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (DeskText.isComposing(context)) {
      return KeyEventResult.ignored;
    }

    if (event is! KeyUpEvent && _isTab(event)) {
      goToTabStop(isForward: !HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }

    // One press counts once, however long it lasts.
    final action = event is KeyDownEvent ? _findAction(event) : null;
    action?.call();
    return action == null ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  bool _isTab(KeyEvent event) => event.logicalKey == LogicalKeyboardKey.tab && !isShortcut(event) && _hasKeyboard;

  /// As in a browser, and in the server's own page there.
  VoidCallback? _findAction(KeyDownEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final platform = widget.services.platform;
    final fullScreen = platform.fullScreen;
    return switch (event.logicalKey) {
      LogicalKeyboardKey.escape when fullScreen?.isOn.value ?? false => fullScreen!.toggle,
      // The remote of a Samsung TV has Escape for its Back key. The TV answers that by itself, once it is let go.
      LogicalKeyboardKey.escape || LogicalKeyboardKey.browserBack when _hasKeyboard => goBack,
      LogicalKeyboardKey.arrowLeft when keyboard.isAltPressed => goBack,
      LogicalKeyboardKey.bracketLeft when keyboard.isMetaPressed => goBack,
      LogicalKeyboardKey.f11 => fullScreen?.toggle,
      // As in the players and games of Windows.
      LogicalKeyboardKey.enter when keyboard.isAltPressed => fullScreen?.toggle,
      LogicalKeyboardKey.keyQ when keyboard.isControlPressed && isShortcut(event) && _canQuit => () => unawaited(
        platform.exit(),
      ),
      _ when DeskText.inUse != null => null,
      // With both, a Mac fills the screen.
      LogicalKeyboardKey.keyF when keyboard.isControlPressed != keyboard.isMetaPressed => _search,
      _ when isShortcut(event) => null,
      LogicalKeyboardKey.keyF => fullScreen?.toggle,
      _ => null,
    };
  }

  /// Remotes have some of the same keys, and mean something else with them.
  bool get _hasKeyboard => widget.services.platform.atHand.value.keyboard;

  /// What has a window can be closed. A Mac has that in its menu, and with another key.
  bool get _canQuit => widget.services.platform.fullScreen != null && widget.services.platform.menus == null;

  /// Nothing over a video, which someone is watching.
  VoidCallback? get _search => switch (widget.session) {
    final Session session when !session.player.hasVideo => () => session.goTo(
      Place.search,
      widget.navigator.currentState!,
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) => widget.child;
}
