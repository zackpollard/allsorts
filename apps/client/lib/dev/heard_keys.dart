import 'package:flutter/services.dart';

/// Which keys of a remote reached the app since somebody last asked.
class HeardKeys {
  /// Each once, however often it was pressed.
  final _names = <String>{};
  bool _isIgnoring = false;

  /// What [press] presses comes from no remote.
  void ignore(void Function() press) {
    _isIgnoring = true;
    try {
      press();
    } finally {
      _isIgnoring = false;
    }
  }

  /// Leaves the key to everybody else.
  bool onKey(KeyEvent event) {
    if (event is KeyDownEvent && !_isIgnoring) {
      final key = event.logicalKey;
      _names.add(key.keyLabel.isEmpty ? '0x${key.keyId.toRadixString(16)}' : key.keyLabel);
    }
    return false;
  }

  List<String> take() {
    final names = [..._names];
    _names.clear();
    return names;
  }
}
