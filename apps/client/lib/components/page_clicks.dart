import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/front_screen.dart';
import '../input/mouse.dart';
import '../input/remote.dart';

/// Something that fills the screen and has others before and after it, for whoever turns them with the mouse. The
/// pointer goes away when it rests.
class PageClicks extends StatefulWidget {
  const PageClicks({
    super.key,
    required this.onPress,
    required this.onTurn,
    this.onHold,
    this.isBusy = false,
    required this.child,
  });

  /// A click at a side is left or right, and one in the middle is select.
  final void Function(RemotePress press) onPress;

  /// With the wheel: 1 goes on, and -1 goes back.
  final void Function(int direction) onTurn;

  /// What holding select does, for the other button.
  final VoidCallback? onHold;

  /// Whether there is something in front to use the pointer for.
  final bool isBusy;
  final Widget child;

  @override
  State<PageClicks> createState() => _PageClicksState();
}

class _PageClicksState extends State<PageClicks> {
  /// How much of the width each side takes.
  static const _side = 0.3;

  Timer? _rest;
  double _turned = 0;

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  void _onMove(Mouse mouse) {
    _rest?.cancel();
    _rest = Timer(controlsTimeout, () => widget.isBusy ? _onMove(mouse) : mouse.hide());
  }

  void _onClick(TapUpDetails click) {
    // The second half of the double click that opened this.
    if (FrontScreen.notePress(context, isTyping: false)) {
      return;
    }

    final place = click.localPosition.dx / context.size!.width;
    final isMirrored = Directionality.of(context) == TextDirection.rtl;
    final key = switch (place) {
      < _side => isMirrored ? RemoteKey.right : RemoteKey.left,
      > 1 - _side => isMirrored ? RemoteKey.left : RemoteKey.right,
      _ => RemoteKey.select,
    };
    widget.onPress(RemotePress(key, isRepeat: false));
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (event) => _scroll((event as PointerScrollEvent).scrollDelta.dy),
      );
    }
  }

  void _scroll(double by) {
    _turned = by.sign == _turned.sign ? _turned + by : by;
    if (_turned.abs() >= wheelNotch) {
      widget.onTurn(_turned.sign.toInt());
      _turned = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final mouse = Mouse.of(context);
    if (mouse == null) {
      return widget.child;
    }

    return Listener(
      onPointerHover: (_) => _onMove(mouse),
      onPointerDown: (_) => _onMove(mouse),
      onPointerSignal: _onSignal,
      onPointerPanZoomUpdate: (event) => _scroll(-event.panDelta.dy),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: _onClick,
        onSecondaryTap: widget.onHold,
        child: widget.child,
      ),
    );
  }
}
