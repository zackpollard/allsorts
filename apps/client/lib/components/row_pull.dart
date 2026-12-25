import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../icons.dart';
import '../theme.dart';

/// Lets fingers pull the rows of a list to other places, each by a grip at its end. Where the row would go is told like
/// any other move of the highlight.
class RowPull {
  const RowPull({required this.onLift, required this.onDrop, required this.onCancel});

  /// Returns whether the row can go elsewhere now. When it cannot, this is asked again as the finger moves on.
  final bool Function(int index) onLift;
  final VoidCallback onDrop;

  /// Called when nobody let go of the row: the system took the finger away, or the list is gone, and maybe the page.
  final VoidCallback onCancel;
}

/// The row that is pulled right now, and the finger that does it. It belongs to the list and not to the grip, because
/// that may be scrolled away under the finger.
class PulledRow extends ChangeNotifier {
  PulledRow({
    required TickerProvider vsync,
    required this.lift,
    required this.boxOf,
    required this.topOf,
    required this.onChange,
    required this.onMove,
    required this.scrollBy,
  }) {
    _ticker = vsync.createTicker(_onTick);
  }

  /// So close to an edge the list goes on, the faster the closer. A finger that is only there has not pulled: it has to
  /// come closer by [kTouchSlop] first.
  static const _edge = 72.0;
  static const _fastest = 900.0;

  /// Lifts a row and returns whom to tell how that ends, whatever the list has by then. Null when it cannot go elsewhere.
  final RowPull? Function(int index) lift;

  /// The list, and how much of it is not under something else.
  final ({RenderBox box, double height}) Function() boxOf;

  /// Where a row begins in that box.
  final double Function(int index) topOf;

  /// Called when a row is lifted, and when it is let go.
  final VoidCallback onChange;

  /// Called with where the top of the row is now.
  final ValueChanged<double> onMove;
  final ValueChanged<double> scrollBy;

  late final Ticker _ticker;
  late final _finger = _GripRecognizer(onMove: _onMove, onEnd: _onEnd);

  Duration _last = Duration.zero;

  /// The row whose grip the finger is on.
  int _index = 0;
  double _y = 0;

  /// The furthest up and down that it was.
  double _highest = 0;
  double _lowest = 0;

  /// How far below the top of the row the finger is.
  double _hold = 0;
  RowPull? _pull;

  /// Where its top is. Null while no row is pulled.
  double? get top => _pull == null ? null : _y - _hold;

  double _placeOf(PointerEvent event) => boxOf().box.globalToLocal(event.position).dy;

  void _onDown(PointerDownEvent event, int index) {
    if (_finger.canBegin(event)) {
      _index = index;
      _y = _highest = _lowest = _placeOf(event);
      _hold = _y - topOf(index);
      _lift();
    }
    _finger.addPointer(event);
  }

  void _lift() {
    _pull = lift(_index);
    if (_pull != null) {
      _last = Duration.zero;
      _ticker.start();
      onChange();
    }
  }

  void _onMove(PointerMoveEvent event) {
    _y = _placeOf(event);
    _highest = min(_highest, _y);
    _lowest = max(_lowest, _y);
    if (_pull == null) {
      _lift();
    }
    if (top case final double top) {
      onMove(top);
      notifyListeners();
    }
  }

  void _onTick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    final (box: _, :height) = boxOf();
    final share = switch (_y) {
      final y when y < _edge && _lowest - y > kTouchSlop => y / _edge - 1,
      final y when y > height - _edge && y - _highest > kTouchSlop => 1 - (height - y) / _edge,
      _ => 0.0,
    };
    if (share != 0) {
      scrollBy(share.clamp(-1, 1) * _fastest * seconds);
      onMove(top!);
    }
  }

  void _onEnd({required bool isDropped}) {
    final pull = _pull;
    if (pull == null) {
      return;
    }

    _pull = null;
    _ticker.stop();
    isDropped ? pull.onDrop() : pull.onCancel();
    onChange();
  }

  @override
  void dispose() {
    if (_pull case final RowPull pull) {
      WidgetsBinding.instance.addPostFrameCallback((_) => pull.onCancel());
    }
    _finger.dispose();
    _ticker.dispose();
    super.dispose();
  }
}

/// What a row is pulled by. Screen readers have the entry of its menu for that.
class RowGrip extends StatelessWidget {
  const RowGrip({super.key, required this.row, required this.index});

  static const _width = 44.0;

  final PulledRow row;
  final int index;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) => row._onDown(event, index),
      child: const SizedBox(
        width: _width,
        height: double.infinity,
        child: Icon(AppIcons.grip, size: 24, color: Palette.textMuted),
      ),
    ),
  );
}

/// Takes every finger on a grip at once, so that the list does not scroll and the row is neither pressed nor held. The
/// first one is followed until it is lifted or taken away. The other buttons of a mouse do what they do on the row.
class _GripRecognizer extends OneSequenceGestureRecognizer {
  _GripRecognizer({required this.onMove, required this.onEnd})
    : super(allowedButtonsFilter: (buttons) => buttons == kPrimaryButton);

  final ValueChanged<PointerMoveEvent> onMove;
  final void Function({required bool isDropped}) onEnd;
  int? _pointer;

  /// Whether a finger that comes down is the one to follow.
  bool canBegin(PointerDownEvent event) => _pointer == null && isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer ??= event.pointer;
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer == _pointer) {
      switch (event) {
        case PointerMoveEvent():
          onMove(event);
        case PointerUpEvent():
          _end(isDropped: true);
        case PointerCancelEvent():
          _end(isDropped: false);
      }
    }
    stopTrackingIfPointerNoLongerDown(event);
  }

  void _end({required bool isDropped}) {
    _pointer = null;
    onEnd(isDropped: isDropped);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'grip';
}
