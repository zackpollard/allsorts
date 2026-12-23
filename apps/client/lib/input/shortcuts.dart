import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/desk_text.dart';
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
  const ShortcutHost({super.key, required this.isAtDesk, required this.child});

  /// A TV answers its own key for going back, and sends that along too.
  final bool isAtDesk;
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
    // One press goes back once, however long it lasts.
    if (event is! KeyDownEvent || !_isBack(event.logicalKey) || DeskText.isComposing) {
      return KeyEventResult.ignored;
    }

    goBack();
    return KeyEventResult.handled;
  }

  /// As in a browser.
  bool _isBack(LogicalKeyboardKey key) {
    final keyboard = HardwareKeyboard.instance;
    return switch (key) {
      LogicalKeyboardKey.escape => true,
      LogicalKeyboardKey.browserBack => widget.isAtDesk,
      LogicalKeyboardKey.arrowLeft => keyboard.isAltPressed,
      LogicalKeyboardKey.bracketLeft => keyboard.isMetaPressed,
      _ => false,
    };
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
