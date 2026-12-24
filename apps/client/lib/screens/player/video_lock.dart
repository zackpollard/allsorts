import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import 'video_hand.dart';

/// Takes every touch away from a video, so that it can lie in a bag or in the hands of a child. Holding it anywhere ends
/// that, and a tap says so.
class VideoLock extends StatefulWidget {
  const VideoLock({super.key, required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  State<VideoLock> createState() => VideoLockState();
}

class VideoLockState extends State<VideoLock> {
  static const _hintDuration = Duration(seconds: 1);

  Timer? _hint;

  @override
  void initState() {
    super.initState();
    // Whoever has just locked it learns how to get out.
    _hint = _startHint();
  }

  @override
  void dispose() {
    _hint?.cancel();
    super.dispose();
  }

  Timer _startHint() => Timer(_hintDuration, () => setState(() => _hint = null));

  /// Says how to end it.
  void explain() {
    _hint?.cancel();
    setState(() => _hint = _startHint());
  }

  void _unlock() {
    unawaited(Feedback.forLongPress(context));
    widget.onUnlock();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: t('unlock'),
    onTap: widget.onUnlock,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: explain,
      onLongPress: _unlock,
      // Otherwise whatever is behind this gets them.
      onScaleUpdate: (_) {},
      child: AnimatedSwitcher(
        duration: focusDuration,
        child: _hint == null
            ? const SizedBox.expand()
            : Align(
                alignment: const Alignment(0, -0.5),
                child: HandSign(icon: AppIcons.lock, text: t('hold_to_unlock')),
              ),
      ),
    ),
  );
}
