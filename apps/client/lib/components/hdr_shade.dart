import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../scope.dart';
import 'observe.dart';
import 'shade.dart';

/// Darkens the whole app while the screen shows a video in HDR, where white would blind people in a dark room.
class HdrShade extends StatelessWidget {
  const HdrShade({super.key, required this.session, required this.child});

  final Session? session;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (session case Session(:final player, :final preferences))
        ObserveAll(
          key: ObjectKey(session),
          [player.playback.isInHdr, preferences.hdrBrightness],
          builder: (context) => TweenAnimationBuilder(
            tween: Tween<double>(end: player.playback.isInHdr.value ? preferences.hdrBrightness.value / 100 : 1),
            duration: shadeDuration,
            builder: (context, brightness, _) => Shade(brightness: brightness),
          ),
        ),
    ],
  );
}
