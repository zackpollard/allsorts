import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../input/hands.dart';
import '../scope.dart';

/// Keeps a finger that comes down here, for what takes hold with the press itself and listens to every step by itself.
/// Nothing else goes along with it then: no list, and no page, not even at the edge of the screen.
class FingerKept extends StatelessWidget {
  const FingerKept({super.key, required this.child});

  static final _gestures = {
    EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
      () => EagerGestureRecognizer(supportedDevices: fingers),
      (_) {},
    ),
  };

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      RawGestureDetector(gestures: _gestures, excludeFromSemantics: true, child: child);
}

/// Has a finger that stays where it is do what holding select does, with a short buzz where there is one. It is no tap any
/// more when it is lifted. A remote that points does the same, because it has no second button as a mouse does.
class FingerHold extends StatelessWidget {
  const FingerHold({super.key, required this.onHold, this.excludeFromSemantics = false, required this.child});

  final VoidCallback? onHold;
  final bool excludeFromSemantics;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    supportedDevices: ServicesScope.of(context).platform.isPointedAt ? null : fingers,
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
