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

/// One step from the level that is.
enum ZoomChange {
  larger,
  smaller,
  reset;

  int _from(int level, DisplayZoom room) => switch (this) {
    larger => room.larger(level),
    smaller => room.smaller(level),
    reset => room.initial,
  };
}

/// Draws everything as large as someone chose. Whoever has a keyboard changes that wherever they are, with the keys of
/// a browser: Ctrl or Cmd with plus, minus and 0.
class ZoomHost extends StatefulWidget {
  const ZoomHost({super.key, required this.level, required this.child});

  /// See [DisplayZoom].
  final Observable<int> level;
  final Widget child;

  /// What the screen has room for now.
  static DisplayZoom roomOf(BuildContext context) => _of(context)._room;

  static void change(BuildContext context, ZoomChange change) => _of(context)._apply(change);

  static String describe(int level) =>
      level == DisplayZoom.automatic ? t('automatic') : t('percent', {'number': level});

  static _ZoomHostState _of(BuildContext context) => context.findAncestorStateOfType<_ZoomHostState>()!;

  @override
  State<ZoomHost> createState() => _ZoomHostState();
}

class _ZoomHostState extends State<ZoomHost> {
  static final _changes = {
    LogicalKeyboardKey.add: ZoomChange.larger,
    LogicalKeyboardKey.equal: ZoomChange.larger,
    LogicalKeyboardKey.numpadAdd: ZoomChange.larger,
    LogicalKeyboardKey.minus: ZoomChange.smaller,
    LogicalKeyboardKey.numpadSubtract: ZoomChange.smaller,
    LogicalKeyboardKey.digit0: ZoomChange.reset,
    LogicalKeyboardKey.numpad0: ZoomChange.reset,
  };

  late final Services _services = ServicesScope.of(context);

  /// Until it is let go, however long Ctrl stays down. The page must not feel it.
  PhysicalKeyboardKey? _taken;

  bool get _isAtDesk => _services.platform.isAtDesk;

  DisplayZoom get _room =>
      TvCanvas.roomOn(context.size!, isAtDesk: _isAtDesk, textScale: MediaQuery.textScalerOf(context).scale(1));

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

  static ZoomChange? _changeOf(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    // On Windows, Ctrl and Alt together type what is third on a key.
    if (keyboard.isAltPressed || !keyboard.isControlPressed && !keyboard.isMetaPressed) {
      return null;
    }

    // Where the digits need Shift, as in France, the key for 0 is something else without it.
    return _changes[event.logicalKey] ?? (event.physicalKey == PhysicalKeyboardKey.digit0 ? ZoomChange.reset : null);
  }

  void _apply(ZoomChange change) {
    final level = widget.level.value = change._from(widget.level.value, _room);
    _services.toasts.show(
      Toast(ZoomHost.describe(level), icon: AppIcons.textSize, subject: 'zoom', duration: signDuration),
    );
  }

  @override
  Widget build(BuildContext context) => Observe(
    widget.level,
    builder: (context, level) => Observe(
      _services.platform.windowButtons,
      builder: (context, windowButtons) =>
          TvCanvas(zoom: level, isAtDesk: _isAtDesk, windowButtons: windowButtons, child: widget.child),
    ),
  );
}
