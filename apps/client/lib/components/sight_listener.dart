import 'package:flutter/widgets.dart';

import '../platform/platform.dart';

/// Hears when nobody can see the app any longer, and when someone can again.
///
/// Flutter speaks of the app as a whole, and only when something changes for that. On a Mac another window of it can still
/// be there, such as the one about the app, or nobody could see it before. So a window that closes counts by itself.
/// Where the program outlives what shows it, such as a page of Android, Flutter goes from nothing at all to in front
/// without a word about being seen in between.
///
/// Whoever watches a video in a small window that leaves the app where it was still sees something of it.
class SightListener {
  /// [onHide] comes once more when a window closes that was out of sight already, as less may go on from then.
  SightListener(ClientPlatform platform, {VoidCallback? onHide, required VoidCallback onShow})
    : _platform = platform,
      _onHide = onHide,
      _onShow = onShow,
      _isInSight = (platform.hasWindow?.value ?? true) && !_unseen.contains(WidgetsBinding.instance.lifecycleState) {
    _lifecycle = AppLifecycleListener(
      onHide: () => _hasWindow && !_isInSmallWindow ? _hide() : null,
      onDetach: () => _hasWindow && _isInSight ? _hide() : null,
      onShow: _onSeen,
      onResume: _onSeen,
    );
    _stop = platform.hasWindow?.listen((hasOne) => hasOne ? _show() : _hide());
    _stopSmall = platform.smallWindow?.isOn.listen((_) => _onSmall());
  }

  static const _unseen = {AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached};

  final ClientPlatform _platform;
  final VoidCallback? _onHide;
  final VoidCallback _onShow;
  late final AppLifecycleListener _lifecycle;
  late final void Function()? _stop;
  late final void Function()? _stopSmall;
  bool _isInSight;

  bool get isInSight => _isInSight;

  bool get _hasWindow => _platform.hasWindow?.value ?? true;

  bool get _isInSmallWindow => switch (_platform.smallWindow) {
    final SmallWindow window => window.isOn.value && !window.takesApp,
    null => false,
  };

  /// Closed while something else is in front.
  void _onSmall() {
    if (_isInSight && !_isInSmallWindow && _unseen.contains(WidgetsBinding.instance.lifecycleState)) {
      _hide();
    }
  }

  void _onSeen() => _hasWindow ? _show() : null;

  void _hide() {
    _isInSight = false;
    _onHide?.call();
  }

  void _show() {
    if (_isInSight) {
      return;
    }

    _isInSight = true;
    _onShow();
  }

  void dispose() {
    _lifecycle.dispose();
    _stop?.call();
    _stopSmall?.call();
  }
}
