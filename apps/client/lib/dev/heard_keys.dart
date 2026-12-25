import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/desk_text.dart';

/// Which keys of a remote reached the app since somebody last asked, and whether somebody uses it at all.
class HeardKeys {
  /// [onUse] is told at once of every key, every finger and every letter.
  HeardKeys({void Function(String what)? onUse}) : _onUse = onUse;

  final void Function(String what)? _onUse;

  /// Each once, however often it was pressed.
  final _names = <String>{};
  bool _isIgnoring = false;

  /// The text in use, and what was in it when this last looked.
  TextEditingController? _field;
  String _text = '';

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

  /// A keyboard on the screen belongs to the system. Whoever touches it touches nothing of the app, and only the text shows it.
  void onFocus() {
    final field = DeskText.inUse?.widget.controller;
    if (field != _field) {
      _field?.removeListener(_onText);
      _field = field?..addListener(_onText);
      _text = field?.text ?? '';
    }
  }

  /// Also called when only the cursor has moved.
  void _onText() {
    final text = _field!.text;
    if (text != _text && !_isIgnoring) {
      _onUse?.call('typed something');
    }
    _text = text;
  }

  List<String> take() {
    final names = [..._names];
    _names.clear();
    return names;
  }
}
