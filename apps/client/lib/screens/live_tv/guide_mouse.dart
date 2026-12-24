import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../components/finger_hold.dart';
import '../../components/pressable.dart';
import '../../constants.dart';
import '../../icons.dart';
import '../../input/front_screen.dart';
import '../../input/hands.dart';
import '../../input/reach.dart';
import '../../theme.dart';

/// Something that moves the guide freely, and lets go of it: the mouse with its button down, or two fingers.
class _Pull {
  _Pull(PointerEvent start) : _tracker = VelocityTracker.withKind(start.kind);

  /// How long it goes on the way it was moving when it was let go, in seconds.
  static const _lasting = 0.2;

  final VelocityTracker _tracker;
  Offset _place = Offset.zero;

  void move(Offset by, {required Duration at}) => _tracker.addPosition(at, _place += by);

  /// How far it would still go.
  Offset get rest => _tracker.getVelocity().pixelsPerSecond * _lasting;
}

/// Lets the mouse point at the channels and at what is on them, press there, and pull all of it both ways. A finger does
/// the same.
class GuideHand extends StatefulWidget {
  const GuideHand({
    super.key,
    required this.onPoint,
    required this.onPress,
    required this.onHold,
    required this.onPull,
    required this.onLetGo,
    required this.child,
  });

  /// Moves the highlight there. Returns false where there is nothing.
  final bool Function(Offset place, {bool isClick}) onPoint;
  final VoidCallback onPress;

  /// For the other button, and for a finger that stays where it is.
  final VoidCallback onHold;

  /// With how far it moved since the last time.
  final ValueChanged<Offset> onPull;

  /// With how far it would go on.
  final ValueChanged<Offset> onLetGo;
  final Widget child;

  @override
  State<GuideHand> createState() => _GuideHandState();
}

class _GuideHandState extends State<GuideHand> {
  /// A mouse that only clicks moves less than this.
  static const _slack = 6.0;

  /// Where the button went down.
  PointerDownEvent? _down;

  /// The last that was heard of it since.
  late PointerEvent _last;
  _Pull? _pull;

  /// Whether the finger that is down has gone to something else, such as the page that it pulls back from the edge.
  bool _isElsewhere = false;
  bool _isOver = false;

  @override
  void dispose() {
    // The mouse still tells of what it does with a button that went down here.
    _down = _pull = null;
    super.dispose();
  }

  void _point(Offset place) {
    final isOver = widget.onPoint(place);
    if (isOver != _isOver) {
      setState(() => _isOver = isOver);
    }
  }

  void _onDown(PointerDownEvent event) {
    // It can also be the second half of a double click that brought the guide here.
    final isLeftOver = FrontScreen.notePress(context, at: event.position, isTyping: false);
    final isMeant = event.buttons & (kPrimaryButton | kSecondaryButton) != 0;
    if (_down == null && isMeant && !isLeftOver && widget.onPoint(event.localPosition, isClick: true)) {
      _down = _last = event;
      _isElsewhere = false;
    }
  }

  void _onMove(PointerMoveEvent event) {
    final down = _down;
    if (event.pointer != down?.pointer || down!.buttons & kPrimaryButton == 0) {
      return;
    }

    _last = event;
    if (_pull case final pull?) {
      widget.onPull(event.localDelta);
      pull.move(event.localDelta, at: event.timeStamp);
    } else if (!fingers.contains(event.kind) && _movedFrom(down).distance >= _slack) {
      _take();
    }
  }

  Offset _movedFrom(PointerDownEvent down) => _last.localPosition - down.localPosition;

  /// From now on the guide goes along. What was there when the hand came down stays with it. A finger can also mean the
  /// page or a list, so it comes here only once it is settled that it means the guide.
  void _take() {
    if (_down case final down? when _pull == null) {
      final by = _movedFrom(down);
      setState(() => _pull = _Pull(_last)..move(by, at: _last.timeStamp));
      widget.onPull(by);
    }
  }

  void _onUp(PointerUpEvent event) {
    final down = _down;
    if (event.pointer != down?.pointer) {
      return;
    }

    if (_pull case final pull?) {
      _letGo(pull.rest);
      _point(event.localPosition);
      return;
    }

    _down = null;
    if (!_isElsewhere && widget.onPoint(event.localPosition, isClick: true)) {
      down!.buttons & kPrimaryButton == 0 ? widget.onHold() : widget.onPress();
    }
  }

  void _onStay() {
    if (_down == null || _pull != null) {
      return;
    }

    // Lifting it then presses nothing.
    _down = null;
    widget.onHold();
  }

  void _onCancel(PointerCancelEvent event) {
    if (event.pointer != _down?.pointer) {
      return;
    }

    _pull == null ? _down = null : _letGo(Offset.zero);
  }

  void _letGo(Offset by) {
    setState(() => _down = _pull = null);
    widget.onLetGo(by);
  }

  @override
  Widget build(BuildContext context) {
    final hands = Hands.of(context);
    if (hands == null) {
      // Across the room, the pointer of a remote only presses.
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (tap) => widget.onPoint(tap.localPosition, isClick: true) ? widget.onPress() : null,
        child: widget.child,
      );
    }

    return Reachable(
      hands: hands,
      isWide: false,
      child: MouseRegion(
        cursor: _pull != null ? SystemMouseCursors.grabbing : (_isOver ? SystemMouseCursors.click : MouseCursor.defer),
        onHover: (event) => event.delta == Offset.zero ? null : _point(event.localPosition),
        child: FingerHold(
          onHold: _onStay,
          excludeFromSemantics: true,
          child: GestureDetector(
            supportedDevices: fingers,
            excludeFromSemantics: true,
            onHorizontalDragStart: (_) => _take(),
            onVerticalDragStart: (_) => _take(),
            // Also when it turns out to go up or down, and then the guide has it after all.
            onHorizontalDragCancel: () => _isElsewhere = true,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _onDown,
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerCancel: _onCancel,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Lets the wheel and two fingers on a touchpad move the guide, wherever the mouse is in it.
class GuideWheel extends StatefulWidget {
  const GuideWheel({super.key, required this.onStep, required this.onPull, required this.onLetGo, required this.child});

  /// Through channels, or sideways through time, with 1 for down and for later. The mouse is at [place] on the screen.
  final void Function(Axis axis, int direction, {required Offset place}) onStep;

  /// See [GuideHand].
  final ValueChanged<Offset> onPull;
  final void Function(Offset by, {required Offset place}) onLetGo;
  final Widget child;

  @override
  State<GuideWheel> createState() => _GuideWheelState();
}

class _GuideWheelState extends State<GuideWheel> {
  /// What was turned, and is not enough for a step yet.
  double _turned = 0;
  Axis _turnedAlong = Axis.vertical;

  _Pull? _pull;

  /// Fingers go up and down, or through time, whichever they began with.
  Axis? _axis;

  @override
  void dispose() {
    // As with the mouse.
    _pull = null;
    super.dispose();
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(event, (event) => _turn(event as PointerScrollEvent));
    }
  }

  void _turn(PointerScrollEvent event) {
    final Offset(:dx, :dy) = event.scrollDelta;
    final isSideways = dx != 0 || HardwareKeyboard.instance.isShiftPressed;
    final axis = isSideways ? Axis.horizontal : Axis.vertical;
    final by = dx != 0 ? dx : dy;
    final goesOn = axis == _turnedAlong && by.sign == _turned.sign;
    _turned = goesOn ? _turned + by : by;
    _turnedAlong = axis;
    if (_turned.abs() >= wheelNotch) {
      widget.onStep(axis, _turned.sign.toInt(), place: event.position);
      _turned = 0;
    }
  }

  void _onFingers(PointerPanZoomUpdateEvent event) {
    final pull = _pull;
    final Offset(:dx, :dy) = event.localPanDelta;
    if (pull == null || dx == 0 && dy == 0) {
      return;
    }

    _axis ??= dx.abs() > dy.abs() ? Axis.horizontal : Axis.vertical;
    final by = _axis == Axis.horizontal ? Offset(dx, 0) : Offset(0, dy);
    pull.move(by, at: event.timeStamp);
    widget.onPull(by);
  }

  void _onLift(PointerPanZoomEndEvent event) {
    final pull = _pull;
    if (pull == null) {
      return;
    }

    _pull = null;
    _axis = null;
    widget.onLetGo(pull.rest, place: event.position);
  }

  @override
  Widget build(BuildContext context) => Hands.of(context) == null
      ? widget.child
      : Listener(
          onPointerSignal: _onSignal,
          onPointerPanZoomStart: (event) => _pull = _Pull(event),
          onPointerPanZoomUpdate: _onFingers,
          onPointerPanZoomEnd: _onLift,
          child: widget.child,
        );
}

/// Goes to an earlier or a later time. For the mouse only: the remote has its arrows for that.
class GuideArrow extends StatelessWidget {
  const GuideArrow({super.key, required this.isLater, required this.onPress});

  static const width = 34.0;

  final bool isLater;

  /// Null where the guide ends.
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Pressable(
      onPress: onPress,
      child: ColoredBox(
        color: Palette.background,
        child: SizedBox(
          width: width,
          height: double.infinity,
          child: Icon(
            isLater ? AppIcons.arrowRight : AppIcons.arrowLeft,
            size: 24,
            color: onPress == null ? Palette.textMuted.withValues(alpha: 0.3) : Palette.text,
          ),
        ),
      ),
    ),
  );
}
