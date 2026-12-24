import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Has a finger that stays where it is do what holding select does. It is no tap any more when it is lifted.
class FingerHold extends StatelessWidget {
  const FingerHold({super.key, required this.onHold, this.excludeFromSemantics = false, required this.child});

  static const _fingers = {PointerDeviceKind.touch, PointerDeviceKind.stylus};

  final VoidCallback? onHold;
  final bool excludeFromSemantics;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    supportedDevices: _fingers,
    excludeFromSemantics: excludeFromSemantics,
    onLongPress: onHold,
    child: child,
  );
}
