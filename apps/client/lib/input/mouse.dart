import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/observe.dart';
import '../scope.dart';
import 'back.dart';
import 'scrolling.dart';
import 'shortcuts.dart';

/// The mouse, for everything on the screen that goes along with it.
class Mouse {
  /// Whether its pointer is on the screen. A key takes it away, and the mouse brings it back.
  final isShown = Observable(true);

  /// Each time it is moved, turned or pressed.
  final uses = StreamController<void>.broadcast(sync: true);

  /// Whether the last thing that happened was that it scrolled. Then it points at what comes under it, and otherwise only
  /// at what it is moved to: a page that opens there has a highlight of its own.
  bool get isScrolling => _isScrolling;
  bool _isScrolling = false;

  /// What someone marked on the page. There is one place at most.
  final marked = Observable<Marked?>(null);

  /// Null where the app does not go along with it, see [ClientPlatform.followsMouse].
  static Mouse? of(BuildContext context) => ServicesScope.maybeOf(context)?.mouse;

  /// What a highlight does after its list was scrolled by hand, see [ListScroll.onHand]. Nothing where there is no
  /// mouse to go along with.
  static VoidCallback? follow(BuildContext context, VoidCallback onHand) => of(context) == null ? null : onHand;

  void show({bool isScrolling = false}) {
    _isScrolling = isScrolling;
    isShown.value = true;
    uses.add(null);
  }

  void hide() {
    endScroll();
    isShown.value = false;
  }

  void endScroll() => _isScrolling = false;
}

/// Text that is marked, and can be copied.
class Marked {
  const Marked(this.text, {required this.clear});

  final String text;
  final VoidCallback clear;

  void copy() => unawaited(Clipboard.setData(ClipboardData(text: text)));
}

/// Sees every page come and go. What was scrolled or marked is then not in front any more.
class MousePages extends NavigatorObserver {
  MousePages(this._mouse);

  final Mouse _mouse;

  @override
  void didChangeTop(Route<Object?> top, Route<Object?>? previous) {
    _mouse.endScroll();
    _mouse.marked.value?.clear();
  }
}

/// Notes what the mouse does anywhere on the screen, and hides its pointer. Its button for going back works everywhere.
class MouseHost extends StatefulWidget {
  const MouseHost({super.key, required this.mouse, required this.child});

  /// See [Mouse.of].
  final Mouse? mouse;
  final Widget child;

  @override
  State<MouseHost> createState() => _MouseHostState();
}

class _MouseHostState extends State<MouseHost> {
  /// These leave the pointer where it is: the mouse can go back too, and Shift does nothing by itself.
  static final _others = {LogicalKeyboardKey.escape, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight};

  @override
  void initState() {
    super.initState();
    if (widget.mouse != null) {
      HardwareKeyboard.instance.addHandler(_onKey);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyUpEvent && !_others.contains(event.logicalKey) && !isShortcut(event)) {
      widget.mouse!.hide();
    } else if (event is KeyDownEvent) {
      widget.mouse!.endScroll();
    }
    return false;
  }

  void _onDown(PointerDownEvent event) {
    widget.mouse!.show();
    if (event.buttons & kBackMouseButton != 0) {
      goBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mouse = widget.mouse;
    if (mouse == null) {
      return widget.child;
    }

    return Listener(
      onPointerDown: _onDown,
      onPointerMove: (_) => mouse.show(),
      // Some desktops say that it moved when only the window did.
      onPointerHover: (event) => event.delta == Offset.zero ? null : mouse.show(),
      onPointerSignal: (event) {
        mouse.show(isScrolling: true);
        scrollListInUse(event);
      },
      onPointerPanZoomUpdate: (_) => mouse.show(isScrolling: true),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          // In front of everything else that has a pointer of its own.
          Positioned.fill(
            child: Observe(
              mouse.isShown,
              builder: (context, isShown) => MouseRegion(
                cursor: isShown ? MouseCursor.defer : SystemMouseCursors.none,
                opaque: false,
                hitTestBehavior: HitTestBehavior.translucent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
