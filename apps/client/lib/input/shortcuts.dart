import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/desk_text.dart';
import '../platform/platform.dart';
import 'back.dart';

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
  const ShortcutHost({super.key, required this.platform, required this.child});

  final ClientPlatform platform;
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
    // One press counts once, however long it lasts.
    final action = event is KeyDownEvent && !DeskText.isComposing ? _findAction(event) : null;
    action?.call();
    return action == null ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  /// As in a browser.
  VoidCallback? _findAction(KeyDownEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final fullScreen = widget.platform.fullScreen;
    return switch (event.logicalKey) {
      LogicalKeyboardKey.escape when fullScreen?.isOn.value ?? false => fullScreen!.toggle,
      LogicalKeyboardKey.escape => goBack,
      // A TV answers its own key for this, and sends that along too.
      LogicalKeyboardKey.browserBack when widget.platform.isAtDesk => goBack,
      LogicalKeyboardKey.arrowLeft when keyboard.isAltPressed => goBack,
      LogicalKeyboardKey.bracketLeft when keyboard.isMetaPressed => goBack,
      _ when isShortcut(event) => null,
      LogicalKeyboardKey.f11 => fullScreen?.toggle,
      LogicalKeyboardKey.keyF when DeskText.inUse == null => fullScreen?.toggle,
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
