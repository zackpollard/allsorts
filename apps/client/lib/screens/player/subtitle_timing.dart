import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../components/way_back.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../input/remote.dart';
import '../../theme.dart';

/// Moves the subtitles in time while the video plays on, so that one can hear when they are right.
Future<void> adjustSubtitleTiming(BuildContext context, Playback playback) => Navigator.of(context).push(
  PageRouteBuilder<void>(
    opaque: false,
    transitionDuration: routeDuration,
    reverseTransitionDuration: routeDuration,
    transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    pageBuilder: (_, _, _) => _SubtitleTiming(playback: playback),
  ),
);

class _SubtitleTiming extends StatelessWidget {
  const _SubtitleTiming({required this.playback});

  final Playback playback;

  bool _onPress(BuildContext context, RemotePress press) {
    final step = press.isRepeat ? heldSubtitleStep : subtitleStep;
    switch (press.key) {
      case RemoteKey.left:
        playback.setSubtitleOffset(playback.subtitleOffset.value + step);
      case RemoteKey.right:
        playback.setSubtitleOffset(playback.subtitleOffset.value - step);
      case RemoteKey.select when !press.isRepeat:
        Navigator.of(context).pop();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    isAutofocused: true,
    onPress: (press) => _onPress(context, press),
    child: Beside(
      child: Align(
        // Below the subtitles that belong at the top.
        alignment: const Alignment(0, -0.5),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
          decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Text(t('subtitle_timing'), style: TextStyles.small),
              Observe(
                playback.subtitleOffset,
                builder: (context, offset) => Text(describeSubtitleOffset(offset), style: TextStyles.heading),
              ),
              Text(t('subtitle_timing_help'), style: TextStyles.small),
            ],
          ),
        ),
      ),
    ),
  );
}

String describeSubtitleOffset(Duration offset) {
  final seconds = formatNumber(offset.inMilliseconds.abs() / 1000, decimals: 1);
  if (offset == Duration.zero) {
    return t('subtitles_as_written');
  }

  return offset.isNegative ? t('subtitles_later', {'seconds': seconds}) : t('subtitles_earlier', {'seconds': seconds});
}
