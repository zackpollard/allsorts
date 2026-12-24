import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import 'hands.dart';

/// Turns the wheel for something that goes step by step, instead of a list that scrolls.
class WheelSteps extends StatefulWidget {
  const WheelSteps({super.key, required this.onStep, required this.child});

  /// With 1 for down and -1 for up. Null where there is nothing to turn.
  final void Function(int direction)? onStep;
  final Widget child;

  @override
  State<WheelSteps> createState() => _WheelStepsState();
}

class _WheelStepsState extends State<WheelSteps> {
  double _turned = 0;

  void _onSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (event) => _turn((event as PointerScrollEvent).scrollDelta.dy),
      );
    }
  }

  void _turn(double by) {
    _turned = by.sign == _turned.sign ? _turned + by : by;
    if (_turned.abs() >= wheelNotch) {
      widget.onStep!(_turned.sign.toInt());
      _turned = 0;
    }
  }

  @override
  Widget build(BuildContext context) => widget.onStep == null || Hands.of(context) == null
      ? widget.child
      : Listener(
          onPointerSignal: _onSignal,
          onPointerPanZoomUpdate: (event) => _turn(-event.panDelta.dy),
          child: widget.child,
        );
}
