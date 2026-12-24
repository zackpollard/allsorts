import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// Which keys of a remote reached the app since somebody last asked, and whether somebody uses it at all.
class HeardKeys {
  /// [onUse] is told at once of every key and every finger.
  HeardKeys({void Function(String what)? onUse}) : _onUse = onUse;

  final void Function(String what)? _onUse;

  /// Each once, however often it was pressed.
  final _names = <String>{};
  bool _isIgnoring = false;

  /// What [press] presses comes from no remote, and from nobody's hand.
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
      final name = key.keyLabel.isEmpty ? '0x${key.keyId.toRadixString(16)}' : key.keyLabel;
      _names.add(name);
      _onUse?.call('pressed $name');
    }
    return false;
  }

  /// A mouse may only lie there, so moving it is not enough.
  void onPointer(PointerEvent event) {
    if (!_isIgnoring &&
        (event is PointerDownEvent || event is PointerScrollEvent || event is PointerPanZoomStartEvent)) {
      _onUse?.call('touched the screen');
    }
  }

  List<String> take() {
    final names = [..._names];
    _names.clear();
    return names;
  }
}
