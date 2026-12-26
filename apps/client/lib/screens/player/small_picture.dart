import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../platform/platform.dart';

/// Takes a video along in the [SmallWindow] when someone leaves the app: by itself where they want that, and else when they
/// ask for it.
class SmallPicture {
  SmallPicture(this._window, {required Setting<bool> isAutomatic}) : _isAutomatic = isAutomatic {
    _stops = [_isAutomatic.listen((_) => _offer()), _window.isOn.listen((_) => _onChange())];
  }

  final SmallWindow _window;
  final Setting<bool> _isAutomatic;
  late final List<void Function()> _stops;

  /// How wide the picture is for its height. Null while nothing plays.
  double? _shape;
  double? _offered;
  bool _isAsked = false;

  Observable<bool> get isOn => _window.isOn;

  /// Whether the page is in it, see [SmallWindow.takesApp].
  bool get holdsPage => isOn.value && _window.takesApp;

  /// Whether the picture has left the page.
  bool get isElsewhere => isOn.value && !_window.takesApp;

  Future<void> leave() => _window.leave();

  /// Tells what plays now. Null when that has ended or stands still, which is nothing to take along. A window that is there
  /// already keeps its shape.
  void follow(double? shape) {
    _shape = shape;
    _offer();
  }

  /// Goes there now. Returns false when the device does not let it.
  Future<bool> enter(double shape) async {
    _isAsked = true;
    _shape = shape;
    _offer();
    final isLet = await _window.enter();
    // An app goes there itself only after this answer. A picture is there by now, unless somebody went back at once.
    _isAsked = isLet && (_window.takesApp || isOn.value);
    _offer();
    return isLet;
  }

  void _onChange() {
    _isAsked = _isAsked && isOn.value;
    _offer();
  }

  void _offer() {
    final shape = _isAsked || _isAutomatic.value ? _shape : null;
    if (shape != _offered && !(shape == null && isOn.value)) {
      _offered = shape;
      unawaited(_window.offer(shape == null ? null : Size(shape, 1)));
    }
  }

  void close() {
    for (final stop in _stops) {
      stop();
    }
    if (_offered != null) {
      unawaited(_window.offer(null));
    }
  }
}
