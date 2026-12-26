import 'package:flutter/services.dart';

import '../../input/back.dart';

/// An LG remote has its Back button come as Escape. Other TVs ask the app to go back.
void hearBackButton() => HardwareKeyboard.instance.addHandler(_onKey);

bool _onKey(KeyEvent event) {
  if (event.logicalKey != LogicalKeyboardKey.escape) {
    return false;
  }

  if (event is KeyDownEvent) {
    goBack();
  }
  return true;
}
