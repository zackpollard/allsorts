import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../../input/front_screen.dart';
import '../../input/hands.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import 'video_hand.dart';

/// Takes the clicks of a mouse on the picture of a video, below everything that lies over it. See [VideoHand] for
/// fingers.
class VideoClicks extends StatefulWidget {
  const VideoClicks({super.key, required this.onPress, required this.onEnter});

  /// Comes a moment after the click, when it was not the first half of a double click. That is for full screen.
  final VoidCallback onPress;

  /// The mouse has come to it, such as from what lies over it.
  final VoidCallback onEnter;

  @override
  State<VideoClicks> createState() => _VideoClicksState();
}

class _VideoClicksState extends State<VideoClicks> {
  static final _mice = PointerDeviceKind.values.toSet().difference(fingers);

  late final AppLifecycleListener _window;

  /// Runs while the window has only just come to the front.
  Timer? _arrival;

  /// Whether the last click was for something else than the picture.
  bool _isMeantElsewhere = false;

  @override
  void initState() {
    super.initState();
    _window = AppLifecycleListener(
      onResume: () {
        _arrival?.cancel();
        _arrival = Timer(arrivalDelay, () {});
      },
    );
  }

  @override
  void dispose() {
    _arrival?.cancel();
    _window.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    if (fingers.contains(event.kind)) {
      return;
    }

    // Some desktops bring the window to the front before they pass the click on, and some after it.
    final state = WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    final isForWindow = state != AppLifecycleState.resumed || (_arrival?.isActive ?? false);
    // It can also be the second half of the double click that started the video.
    _isMeantElsewhere = FrontScreen.notePress(context, at: event.position, isTyping: false) || isForWindow;
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => widget.onEnter(),
    child: Listener(
      onPointerDown: _onDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        supportedDevices: _mice,
        onTap: () => _isMeantElsewhere ? null : widget.onPress(),
        onDoubleTap: ServicesScope.of(context).platform.fullScreen?.toggle,
      ),
    ),
  );
}
