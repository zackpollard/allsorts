import 'dart:async';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/front_screen.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/wheel.dart';
import 'finger_hold.dart';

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

  /// What holding select does, for the other button and for a finger that stays where it is.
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

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  void _onMove(Hands hands) {
    _rest?.cancel();
    _rest = Timer(controlsTimeout, () => widget.isBusy ? _onMove(hands) : hands.hideMouse());
  }

  void _onClick(TapUpDetails click) {
    // The second half of the double click that opened this.
    if (FrontScreen.notePress(context, at: click.globalPosition, isTyping: false)) {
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

  @override
  Widget build(BuildContext context) {
    final hands = Hands.of(context);
    if (hands == null) {
      return widget.child;
    }

    return Listener(
      onPointerHover: (_) => _onMove(hands),
      onPointerDown: (_) => _onMove(hands),
      child: WheelSteps(
        onStep: widget.onTurn,
        child: FingerHold(
          onHold: widget.onHold,
          excludeFromSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapUp: _onClick,
            onSecondaryTap: widget.onHold,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
