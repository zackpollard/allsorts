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

/// Something that moves the guide, and lets go of it: the mouse with its button down, a finger, or two on a touchpad.
class _Pull {
  _Pull(PointerEvent start, {this.axis}) : _tracker = VelocityTracker.withKind(start.kind);

  /// How long the guide goes on the way a hand was moving when it let go, in seconds.
  static const _lasting = 0.2;

  /// The same for a finger, which throws it as it throws a list.
  static const _thrown = 0.5;

  final VelocityTracker _tracker;
  Offset _place = Offset.zero;

  /// The only way it goes. Null for the mouse, which goes both ways at once, and for fingers that have not begun.
  Axis? axis;

  /// What of [by] counts.
  Offset along(Offset by) => switch (axis) {
    Axis.horizontal => Offset(by.dx, 0),
    Axis.vertical => Offset(0, by.dy),
    null => by,
  };

  void move(Offset by, {required Duration at}) => _tracker.addPosition(at, _place += by);

  /// How far it would still go.
  Offset get rest => _tracker.getVelocity().pixelsPerSecond * _lasting;

  Offset get thrown => _tracker.getVelocity().pixelsPerSecond * _thrown;
}

/// Lets the mouse point at the channels and at what is on them, press there, and pull all of it both ways. A finger does
/// the same, but keeps to the way it began, because nobody pulls quite straight. It can also throw the guide, and catch
/// it again.
class GuideHand extends StatefulWidget {
  const GuideHand({
    super.key,
    required this.onPoint,
    required this.onPress,
    required this.onHold,
    required this.onPull,
    required this.onLetGo,
    required this.onThrow,
    required this.onCatch,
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

  /// The same for a finger. It also puts back what was caught between two places.
  final ValueChanged<Offset> onThrow;

  /// Holds what was thrown. Returns false when nothing was moving any more.
  final bool Function() onCatch;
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

  /// Whether the finger that is down has caught the guide on its way. Then it means nothing that is there.
  bool _hasCaught = false;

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
    if (_down != null || !isMeant || isLeftOver) {
      return;
    }

    _hasCaught = widget.onCatch();
    if (_hasCaught || widget.onPoint(event.localPosition, isClick: true)) {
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
      final by = pull.along(event.localDelta);
      widget.onPull(by);
      pull.move(by, at: event.timeStamp);
    } else if (!fingers.contains(event.kind) && _movedFrom(down).distance >= _slack) {
      _take();
    }
  }

  Offset _movedFrom(PointerDownEvent down) => _last.localPosition - down.localPosition;

  /// From now on the guide goes along. What was there when the mouse came down stays with it. A finger can also mean the
  /// page or a list, so it comes here only once it is settled that it means the guide, and which way. It has gone too far
  /// by then for the guide to follow at once, and lists do not either.
  void _take([Axis? axis]) {
    if (_down case final down? when _pull == null) {
      final by = axis == null ? _movedFrom(down) : Offset.zero;
      setState(() => _pull = _Pull(_last, axis: axis)..move(by, at: _last.timeStamp));
      widget.onPull(by);
    }
  }

  void _onUp(PointerUpEvent event) {
    final down = _down;
    if (event.pointer != down?.pointer) {
      return;
    }

    if (_pull case final pull?) {
      _letGo(pull);
      if (!fingers.contains(event.kind)) {
        _point(event.localPosition);
      }
      return;
    }

    _down = null;
    if (_hasCaught) {
      widget.onThrow(Offset.zero);
      return;
    }
    if (!_isElsewhere && widget.onPoint(event.localPosition, isClick: true)) {
      down!.buttons & kPrimaryButton == 0 ? widget.onHold() : widget.onPress();
    }
  }

  void _onStay() {
    if (_down == null || _pull != null || _hasCaught) {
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

    final isHeld = _pull != null || _hasCaught;
    setState(() => _down = _pull = null);
    if (isHeld) {
      widget.onThrow(Offset.zero);
    }
  }

  void _letGo(_Pull pull) {
    setState(() => _down = _pull = null);
    pull.axis == null ? widget.onLetGo(pull.rest) : widget.onThrow(pull.along(pull.thrown));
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
            onHorizontalDragStart: (_) => _take(Axis.horizontal),
            onVerticalDragStart: (_) => _take(Axis.vertical),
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

  /// Fingers go up and down, or through time, whichever they began with.
  _Pull? _pull;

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

    pull.axis ??= dx.abs() > dy.abs() ? Axis.horizontal : Axis.vertical;
    final by = pull.along(event.localPanDelta);
    pull.move(by, at: event.timeStamp);
    widget.onPull(by);
  }

  void _onLift(PointerPanZoomEndEvent event) {
    final pull = _pull;
    if (pull == null) {
      return;
    }

    _pull = null;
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
