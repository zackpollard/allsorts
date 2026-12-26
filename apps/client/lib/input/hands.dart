import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../components/observe.dart';
import '../platform/platform.dart';
import '../scope.dart';
import 'back.dart';
import 'reach.dart';
import 'remote.dart';
import 'scrolling.dart';
import 'shortcuts.dart';
import 'tab_stops.dart';

/// Whatever is no mouse and no touchpad. Some helpers for people who cannot touch the screen do not say what they are.
const fingers = {
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

/// What someone uses the app with.
enum Hand { keys, mouse, finger }

/// What people do besides pressing keys, for everything on the screen that goes along with it.
class Hands {
  Hands(AtHand atHand)
    : inUse = Observable(switch (atHand) {
        (touch: true, pointer: _, keyboard: _) => Hand.finger,
        (touch: false, pointer: true, keyboard: _) => Hand.mouse,
        _ => Hand.keys,
      });

  /// Goes by the last press, because someone can have a keyboard, a mouse and fingers at once. Until the first one, by
  /// what there is. The pointer of a mouse is on the screen for as long as that is in use.
  final Observable<Hand> inUse;

  /// Each time the mouse is moved, turned or pressed, and each time a finger comes down.
  final uses = StreamController<void>.broadcast(sync: true);

  /// Whether the last thing that happened was that the mouse scrolled. Then it points at what comes under it, and
  /// otherwise only at what it is moved to: a page that opens there has a highlight of its own.
  bool get isScrolling => _isScrolling;
  bool _isScrolling = false;

  /// Where in the window the last press was, and null when that was a key. For [FrontScreen.notePress].
  Offset? pressed;

  /// Everything there is to press, on every page there is.
  final reachable = <RenderReachable>{};

  /// What someone marked on the page. There is one place at most.
  final marked = Observable<Marked?>(null);

  /// Null where there are only keys. That is across the room, unless the remote points, see [ClientPlatform.isPointedAt].
  static Hands? of(BuildContext context) => ServicesScope.maybeOf(context)?.hands;

  /// Those an arm away from the screen. Across the room a pointer is only another way to press what the keys press: nothing
  /// is marked, collected or pulled with it, and no part of the page is there for it alone.
  static Hands? near(BuildContext context) {
    final services = ServicesScope.maybeOf(context);
    return services != null && services.platform.isNear ? services.hands : null;
  }

  /// What a highlight does after its list was scrolled by hand, see [ListScroll.onHand]. Nothing where that cannot be.
  static VoidCallback? follow(BuildContext context, VoidCallback onHand) => of(context) == null ? null : onHand;

  /// Whether fingers are in use. They touch what they mean, so nothing is highlighted then, and all names are as bright
  /// as the highlighted one is otherwise. Whoever asks is built anew when that changes.
  static bool areFingers(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FingersScope>()?.areInUse ?? false;

  /// Whether the device has a touchscreen, whatever is in use right now.
  static bool canTouch(BuildContext context) => ServicesScope.maybeOf(context)?.platform.atHand.value.touch ?? false;

  bool get hasMouse => inUse.value == Hand.mouse;

  bool get hasFinger => inUse.value == Hand.finger;

  void useMouse({bool isScrolling = false}) {
    _isScrolling = isScrolling;
    inUse.value = Hand.mouse;
    uses.add(null);
  }

  void useFinger() {
    endScroll();
    inUse.value = Hand.finger;
    uses.add(null);
  }

  void useKeys() {
    endScroll();
    inUse.value = Hand.keys;
  }

  /// Takes the pointer off the screen. The mouse brings it back.
  void hideMouse() => hasMouse ? useKeys() : null;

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
class HandsOnPages extends NavigatorObserver {
  HandsOnPages(this._hands);

  final Hands _hands;

  @override
  void didChangeTop(Route<Object?> top, Route<Object?>? previous) {
    _hands.endScroll();
    _hands.marked.value?.clear();
  }
}

/// Notes what someone uses anywhere on the screen, and hides the pointer of the mouse. Its button for going back works
/// everywhere.
class HandsHost extends StatefulWidget {
  const HandsHost({super.key, required this.hands, required this.child});

  /// See [Hands.of].
  final Hands? hands;
  final Widget child;

  @override
  State<HandsHost> createState() => _HandsHostState();
}

class _HandsHostState extends State<HandsHost> {
  /// These leave the pointer where it is: the mouse can go back too, and Shift does nothing by itself.
  static final _others = {LogicalKeyboardKey.escape, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight};

  /// A key that showed after a finger where the highlight is, until it is let go.
  LogicalKeyboardKey? _shownBy;

  @override
  void initState() {
    super.initState();
    if (widget.hands != null) {
      HardwareKeyboard.instance.addHandler(_onKey);
      FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKey);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKey);
    if (widget.hands != null) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    }
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    final hands = widget.hands!;
    if (hands.hasMouse && event is! KeyUpEvent && !_others.contains(event.logicalKey) && !isShortcut(event)) {
      hands.useKeys();
    } else if (event is KeyDownEvent) {
      hands.endScroll();
    }
    return false;
  }

  /// Nobody knows after a finger where the highlight is. So the first key that would move or press it only shows it.
  /// Others, such as those for the volume, are pressed with a finger on the screen too.
  KeyEventResult _onEarlyKey(KeyEvent event) {
    final isGoingOn = event is! KeyDownEvent && event.logicalKey == _shownBy;
    if (isGoingOn) {
      _shownBy = event is KeyUpEvent ? null : _shownBy;
      return KeyEventResult.handled;
    }

    final hands = widget.hands!;
    if (!hands.hasFinger || event is! KeyDownEvent || isShortcut(event) || !isForHighlight(event.logicalKey)) {
      return KeyEventResult.ignored;
    }

    hands.useKeys();
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || !isHighlighted(focus)) {
      return KeyEventResult.ignored;
    }

    _shownBy = event.logicalKey;
    return KeyEventResult.handled;
  }

  /// What a press meets is looked up before anyone hears of it, and a finger has more room than a mouse, see [Reach].
  /// Devices tell of a new one each time a finger is about to come down.
  void _onPointer(PointerEvent event) {
    if (event is PointerAddedEvent && event.kind == PointerDeviceKind.touch) {
      widget.hands!.useFinger();
    }
  }

  void _onDown(PointerDownEvent event) {
    if (fingers.contains(event.kind)) {
      return widget.hands!.useFinger();
    }

    widget.hands!.useMouse();
    if (event.buttons & kBackMouseButton != 0) {
      goBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hands = widget.hands;
    if (hands == null) {
      return widget.child;
    }

    return Listener(
      onPointerDown: _onDown,
      onPointerMove: (event) => fingers.contains(event.kind) ? null : hands.useMouse(),
      // Some desktops say that it moved when only the window did. A pen hovers too.
      onPointerHover: (event) => event.delta == Offset.zero || fingers.contains(event.kind) ? null : hands.useMouse(),
      onPointerSignal: (event) {
        hands.useMouse(isScrolling: true);
        scrollListInUse(event);
      },
      onPointerPanZoomUpdate: (_) => hands.useMouse(isScrolling: true),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Observe(
            hands.inUse,
            builder: (context, hand) => _FingersScope(
              areInUse: hand == Hand.finger,
              child: Reach(hands: hands, child: widget.child),
            ),
          ),
          // In front of everything else that has a pointer of its own.
          Positioned.fill(
            child: Observe(
              hands.inUse,
              builder: (context, hand) => MouseRegion(
                cursor: hand == Hand.keys ? SystemMouseCursors.none : MouseCursor.defer,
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

class _FingersScope extends InheritedWidget {
  const _FingersScope({required this.areInUse, required super.child});

  final bool areInUse;

  @override
  bool updateShouldNotify(_FingersScope old) => old.areInUse != areInUse;
}
