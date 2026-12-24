import 'package:flutter/widgets.dart';

import '../input/front_screen.dart';
import '../input/hands.dart';
import '../input/reach.dart';
import 'desk_text.dart';
import 'finger_hold.dart';

/// One of the things in an area that a mouse or a finger can press. The remote moves the highlight of the area instead,
/// so this has no focus of its own.
class Pressable extends StatelessWidget {
  const Pressable({
    super.key,
    required this.onPress,
    this.onHighlight,
    this.onHold,
    this.isTyping = false,
    required this.child,
  });

  /// The same as select there. Null while there is nothing to press.
  final VoidCallback? onPress;

  /// Moves the highlight of the area here. When it is [isPointed] at, that is the mouse going over it: then everything
  /// stays in its place. Something that lies in another one, such as the picture on a card, moves it to that.
  final void Function({required bool isPointed})? onHighlight;

  /// The same as holding select there. For the mouse that is its other button, and for a finger to stay where it is.
  final VoidCallback? onHold;

  /// Whether it types something, which goes on from one page to the next.
  final bool isTyping;
  final Widget child;

  /// Going over it leaves someone's typing alone. A click does not.
  void _point(BuildContext context, {bool isClick = false}) {
    final onHighlight = this.onHighlight ?? context.findAncestorWidgetOfExactType<Pressable>()?.onHighlight;
    if (onHighlight == null) {
      return;
    }

    onHighlight(isPointed: true);
    final area = Focus.maybeOf(context, createDependency: false);
    if (area != null && !area.hasPrimaryFocus && (isClick || DeskText.inUse == null)) {
      area.requestFocus();
    }
  }

  /// A double click opens a page once, see [FrontScreen.notePress].
  void _press(BuildContext context, TapUpDetails tap) {
    if (!FrontScreen.notePress(context, at: tap.globalPosition, isTyping: isTyping)) {
      _point(context, isClick: true);
      onPress!();
    }
  }

  void _hold(BuildContext context) {
    _point(context, isClick: true);
    onHold!();
  }

  @override
  Widget build(BuildContext context) {
    final hands = Hands.of(context);
    if (hands == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPress == null
            ? null
            : () {
                onHighlight?.call(isPointed: false);
                onPress!();
              },
        child: child,
      );
    }

    return Reachable(
      hands: hands,
      isWide: onPress != null,
      child: MouseRegion(
        cursor: onPress == null ? MouseCursor.defer : SystemMouseCursors.click,
        onEnter: (_) => hands.isScrolling ? _point(context) : null,
        onHover: (event) => event.delta == Offset.zero ? null : _point(context),
        child: FingerHold(
          onHold: onHold == null ? null : () => _hold(context),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: onPress == null ? null : (tap) => _press(context, tap),
            onSecondaryTap: onHold == null ? null : () => _hold(context),
            child: child,
          ),
        ),
      ),
    );
  }
}
