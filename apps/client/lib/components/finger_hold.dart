import 'dart:async';

import 'package:flutter/widgets.dart';

import '../input/hands.dart';

/// Has a finger that stays where it is do what holding select does, with a short buzz where there is one. It is no tap any
/// more when it is lifted.
class FingerHold extends StatelessWidget {
  const FingerHold({super.key, required this.onHold, this.excludeFromSemantics = false, required this.child});

  final VoidCallback? onHold;
  final bool excludeFromSemantics;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    supportedDevices: fingers,
    excludeFromSemantics: excludeFromSemantics,
    onLongPress: onHold == null
        ? null
        : () {
            unawaited(Feedback.forLongPress(context));
            onHold!();
          },
    child: child,
  );
}
