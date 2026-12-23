import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import 'observe.dart';
import 'toasts.dart';
import 'tv_canvas.dart';

/// Draws everything as large as someone chose. Whoever has a keyboard changes that wherever they are, with the keys of
/// a browser: Ctrl or Cmd with plus, minus and 0.
class ZoomHost extends StatefulWidget {
  const ZoomHost({super.key, required this.level, required this.child});

  /// In percent, see [DisplayZoom].
  final Observable<int> level;
  final Widget child;

  /// What the screen has room for now.
  static DisplayZoom roomOf(BuildContext context) => context.findAncestorStateOfType<_ZoomHostState>()!._room;

  @override
  State<ZoomHost> createState() => _ZoomHostState();
}

typedef _Change = int Function(DisplayZoom room, int level);

class _ZoomHostState extends State<ZoomHost> {
  static final _changes = <LogicalKeyboardKey, _Change>{
    for (final key in [LogicalKeyboardKey.add, LogicalKeyboardKey.equal, LogicalKeyboardKey.numpadAdd])
      key: (room, level) => room.larger(level),
    for (final key in [LogicalKeyboardKey.minus, LogicalKeyboardKey.numpadSubtract])
      key: (room, level) => room.smaller(level),
    for (final key in [LogicalKeyboardKey.digit0, LogicalKeyboardKey.numpad0]) key: _reset,
  };

  static int _reset(DisplayZoom room, int level) => DisplayZoom.usual;

  late final Services _services = ServicesScope.of(context);

  /// Until it is let go, however long Ctrl stays down. The page must not feel it.
  PhysicalKeyboardKey? _taken;

  bool get _isAtDesk => _services.platform.isAtDesk;

  DisplayZoom get _room => TvCanvas.roomOn(context.size!, isAtDesk: _isAtDesk);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    final change = _changeOf(event);
    if (event is KeyDownEvent) {
      _taken = change == null ? null : event.physicalKey;
    }
    if (event.physicalKey != _taken) {
      return KeyEventResult.ignored;
    }

    if (event is KeyUpEvent) {
      _taken = null;
    } else if (change != null) {
      _apply(change);
    }
    return KeyEventResult.handled;
  }

  static _Change? _changeOf(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    // On Windows, Ctrl and Alt together type what is third on a key.
    if (keyboard.isAltPressed || !keyboard.isControlPressed && !keyboard.isMetaPressed) {
      return null;
    }

    // Where the digits need Shift, as in France, the key for 0 is something else without it.
    return _changes[event.logicalKey] ?? (event.physicalKey == PhysicalKeyboardKey.digit0 ? _reset : null);
  }

  void _apply(_Change change) {
    final level = widget.level.value = change(_room, widget.level.value);
    _services.toasts.show(
      Toast(t('percent', {'number': level}), icon: AppIcons.textSize, subject: 'zoom', duration: zoomSignDuration),
    );
  }

  @override
  Widget build(BuildContext context) => Observe(
    widget.level,
    builder: (context, level) => TvCanvas(zoom: level, isAtDesk: _isAtDesk, child: widget.child),
  );
}
