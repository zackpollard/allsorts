import 'dart:async';

import 'package:flutter/widgets.dart';

import 'computer.dart';

/// Lets input methods for other scripts work only where words are typed. On Windows and a Mac, Flutter leaves them on for
/// passwords too: they would show one in a window of their own. On Windows they would also take the letters and digits
/// that are commands.
class InputMethods {
  bool? _isOn;

  void follow() {
    FocusManager.instance.addListener(_tell);
    _tell();
  }

  void _tell() {
    final field = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();
    final isOn = field != null && field.keyboardType != TextInputType.visiblePassword;
    if (isOn != _isOn) {
      _isOn = isOn;
      unawaited(Computer.channel.invokeMethod<void>('allowInputMethods', isOn));
    }
  }
}
