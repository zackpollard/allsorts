import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../icons.dart';
import '../theme.dart';

/// Lets fingers pull the rows of a list to other places, each by a grip at its end. Where the row would go is told like
/// any other move of the highlight.
class RowPull {
  const RowPull({required this.onLift, required this.onDrop, required this.onCancel});

  /// Returns whether the row can go elsewhere now.
  final bool Function(int index) onLift;
  final VoidCallback onDrop;
  final VoidCallback onCancel;
}

/// The row that is pulled right now, and the finger that does it. It belongs to the list and not to the grip, because
/// that may be scrolled away under the finger.
class PulledRow extends ChangeNotifier {
  PulledRow({
    required TickerProvider vsync,
    required this.pullOf,
    required this.boxOf,
    required this.topOf,
    required this.onChange,
    required this.onMove,
    required this.scrollBy,
  }) {
    _ticker = vsync.createTicker(_onTick);
  }

  /// So close to an edge the list goes on, the faster the closer.
  static const _edge = 72.0;
  static const _fastest = 900.0;

  final RowPull? Function() pullOf;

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
  late final _finger = _GripRecognizer()
    ..onUpdate = _onUpdate
    ..onEnd = ((_) => _end(isDropped: true))
    ..onCancel = (() => _end(isDropped: false));

  Duration _last = Duration.zero;
  double _y = 0;

  /// How far below the top of the row the finger is.
  double _hold = 0;

  /// What it was lifted with, and is let go with, whatever the list has by then.
  RowPull? _pull;

  bool get _isOn => _pull != null;

  /// Where its top is. Null while no row is pulled.
  double? get top => _isOn ? _y - _hold : null;

  void _onDown(PointerDownEvent event, int index) {
    final pull = pullOf();
    if (_isOn || pull == null || !pull.onLift(index)) {
      return;
    }

    _pull = pull;
    _y = boxOf().box.globalToLocal(event.position).dy;
    _hold = _y - topOf(index);
    _last = Duration.zero;
    _finger.addPointer(event);
    _ticker.start();
    onChange();
  }

  void _onUpdate(DragUpdateDetails details) {
    _y = boxOf().box.globalToLocal(details.globalPosition).dy;
    onMove(top!);
    notifyListeners();
  }

  void _onTick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    final (box: _, :height) = boxOf();
    final share = _y < _edge ? _y / _edge - 1 : (_y > height - _edge ? 1 - (height - _y) / _edge : 0.0);
    if (share != 0) {
      scrollBy(share.clamp(-1, 1) * _fastest * seconds);
      onMove(top!);
    }
  }

  void _end({required bool isDropped}) {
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

/// Takes the finger at once, so that the list does not scroll and the row is neither pressed nor held.
class _GripRecognizer extends VerticalDragGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
