import 'package:flutter/services.dart';

/// Which keys of a remote reached the app since somebody last asked.
class HeardKeys {
  /// Each once, however often it was pressed.
  final _names = <String>{};

  /// Leaves the key to everybody else.
  bool onKey(KeyEvent event) {
    if (event is KeyDownEvent) {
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
