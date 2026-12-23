import 'package:flutter/services.dart';

/// Whether what goes down now belongs to a shortcut, and not to what has focus.
bool get isShortcut {
  final keyboard = HardwareKeyboard.instance;
  return keyboard.isControlPressed || keyboard.isAltPressed || keyboard.isMetaPressed;
}
