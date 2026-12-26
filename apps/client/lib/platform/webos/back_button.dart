import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../input/back.dart';

/// An LG remote has its Back button come as Escape. Other TVs ask the app to go back, once nothing in it has a use for the
/// button, such as the screensaver.
void hearBackButton() => FocusManager.instance.addLateKeyEventHandler(_onKey);

KeyEventResult _onKey(KeyEvent event) {
  if (event.logicalKey != LogicalKeyboardKey.escape) {
    return KeyEventResult.ignored;
  }

  if (event is KeyDownEvent) {
    goBack();
  }
  return KeyEventResult.handled;
}
