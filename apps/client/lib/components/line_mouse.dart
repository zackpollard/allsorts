import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../input/front_screen.dart';
import '../input/hands.dart';
import '../input/reach.dart';
import '../theme.dart';
import 'finger_hold.dart';

/// Where on a line a mouse is, from 0 to 1. A hand cannot tell apart what is nearer than [reach].
typedef LineSpot = ({double share, double reach});

/// What stands above a line, at [share] of it.
typedef LineHint = ({double share, Widget child});

/// Lets a mouse go along a line from a beginning to an end. Pointing says what is there. A press or a drag takes hold of
/// it, and only letting go means it: Escape leaves everything as it was.
class LineMouse extends StatefulWidget {
  const LineMouse({
    super.key,
    required this.describe,
    required this.onHold,
    required this.onDrop,
    required this.onCancel,
    this.onPoint,
    required this.child,
  });

  /// What is there. Only this is built while the mouse goes along the line.
  final LineHint Function(BuildContext context, LineSpot spot) describe;

  /// With a press, and for each move until it is let go.
  final ValueChanged<LineSpot> onHold;
  final VoidCallback onDrop;
  final VoidCallback onCancel;

  /// Whether something of its own is above the line now, or no longer.
  final ValueChanged<bool>? onPoint;

  /// The line, from side to side.
  final Widget child;

  @override
  State<LineMouse> createState() => _LineMouseState();
}

class _LineMouseState extends State<LineMouse> {
  /// In units of the page.
  static const _reach = 4.0;

  final _hint = OverlayPortalController();
  final _spot = ValueNotifier<LineSpot?>(null);
  Hands? _hands;
  void Function()? _stop;

  /// The one that is down.
  int? _held;
  bool _isOver = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hands == null) {
      _hands = Hands.of(context);
      _stop = _hands?.inUse.listen((hand) => hand == Hand.mouse || _held != null ? null : _point(null));
    }
  }

  @override
  void dispose() {
    _stop?.call();
    if (_held != null) {
      // The mouse still tells of what it does with the button that went down here.
      _held = null;
      FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
      final onCancel = widget.onCancel;
      // Not while the page is being built.
      WidgetsBinding.instance.addPostFrameCallback((_) => onCancel());
    }
    _spot.dispose();
    super.dispose();
  }

  LineSpot _spotAt(Offset place) {
    final width = context.size!.width;
    final share = (place.dx / width).clamp(0.0, 1.0);
    return (share: Directionality.of(context) == TextDirection.ltr ? share : 1 - share, reach: _reach / width);
  }

  void _point(LineSpot? spot) {
    final isShown = spot != null;
    _spot.value = spot ?? _spot.value;
    if (isShown != _hint.isShowing) {
      isShown ? _hint.show() : _hint.hide();
      widget.onPoint?.call(isShown);
    }
  }

  void _onDown(PointerDownEvent event) {
    // It can also be the second half of a double click that brought the line here.
    final isLeftOver = FrontScreen.notePress(context, at: event.position, isTyping: false);
    if (_held != null || isLeftOver || event.buttons & kPrimaryButton == 0) {
      return;
    }

    _held = event.pointer;
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _hold(event);
  }

  void _hold(PointerEvent event) {
    final spot = _spotAt(event.localPosition);
    _point(spot);
    widget.onHold(spot);
  }

  void _onMove(PointerMoveEvent event) => event.pointer == _held ? _hold(event) : null;

  void _onUp(PointerUpEvent event) {
    if (event.pointer == _held) {
      _letGo();
      widget.onDrop();
    }
  }

  void _cancel() {
    if (_held != null) {
      _letGo();
      widget.onCancel();
    }
  }

  void _letGo() {
    _held = null;
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    if (!_isOver) {
      _point(null);
    }
  }

  /// Before anything else, which would leave full screen or the page.
  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }

    _cancel();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (_hands == null) {
      // Across the room, the pointer of a remote only presses.
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (tap) {
          widget.onHold(_spotAt(tap.localPosition));
          widget.onDrop();
        },
        child: widget.child,
      );
    }

    return Reachable(
      hands: _hands!,
      isWide: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (event) {
          _isOver = true;
          // It can also come under a pointer that nobody sees.
          if (_hands!.hasMouse && _held == null) {
            _point(_spotAt(event.localPosition));
          }
        },
        onHover: (event) => event.delta == Offset.zero ? null : _point(_spotAt(event.localPosition)),
        onExit: (_) {
          _isOver = false;
          if (_held == null) {
            _point(null);
          }
        },
        child: FingerKept(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: (event) => event.pointer == _held ? _cancel() : null,
            child: OverlayPortal.overlayChildLayoutBuilder(
              controller: _hint,
              overlayChildBuilder: _buildHint,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }

  /// Over everything else on the page.
  Widget _buildHint(BuildContext context, OverlayChildLayoutInfo line) {
    final place = MatrixUtils.transformPoint(line.childPaintTransform, Offset.zero) & line.childSize;
    final isMirrored = Directionality.of(context) == TextDirection.rtl;
    return IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: _spot,
        builder: (context, spot, _) {
          final (:share, :child) = widget.describe(context, spot!);
          return CustomSingleChildLayout(
            delegate: _AboveLine(line: place, share: isMirrored ? 1 - share : share),
            child: child,
          );
        },
      ),
    );
  }
}

/// What there is at a place on a line, in words.
class LineLabel extends StatelessWidget {
  const LineLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 520),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    decoration: BoxDecoration(color: Palette.surfaceRaised, borderRadius: BorderRadius.circular(Sizes.radius)),
    child: Text(text, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}

/// Puts something above a place on a line, but never past its ends.
class _AboveLine extends SingleChildLayoutDelegate {
  const _AboveLine({required this.line, required this.share});

  static const _gap = 10.0;

  final Rect line;

  /// From the left.
  final double share;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: line.width, maxHeight: line.top);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final farthest = line.right - childSize.width;
    final left = line.left + line.width * share - childSize.width / 2;
    return Offset(
      farthest < line.left ? line.left : left.clamp(line.left, farthest),
      line.top - _gap - childSize.height,
    );
  }

  @override
  bool shouldRelayout(_AboveLine old) => old.line != line || old.share != share;
}
