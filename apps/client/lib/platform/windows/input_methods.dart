import 'dart:async';

import 'package:flutter/widgets.dart';

import '../shared/computer.dart';

/// Lets input methods for other scripts work only where words are typed. On Windows, Flutter leaves them on wherever
/// someone is: they would show a password in a window of their own, and take the letters and digits that are commands.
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
