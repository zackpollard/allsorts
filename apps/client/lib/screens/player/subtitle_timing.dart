import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../components/pressable.dart';
import '../../components/way_back.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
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

  /// Keeps the arrows in their place while the text between them changes.
  static const _textWidth = 220.0;

  final Playback playback;

  void _move(Duration by) => playback.setSubtitleOffset(playback.subtitleOffset.value + by);

  bool _onPress(BuildContext context, RemotePress press) {
    final step = press.isRepeat ? heldSubtitleStep : subtitleStep;
    switch (press.key) {
      case RemoteKey.left:
        _move(step);
      case RemoteKey.right:
        _move(-step);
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
              if (ServicesScope.of(context).platform.isAtDesk)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  // Time runs from left to right in every language.
                  textDirection: TextDirection.ltr,
                  spacing: 8,
                  children: [
                    _buildArrow(AppIcons.rewind, heldSubtitleStep),
                    _buildArrow(AppIcons.arrowLeft, subtitleStep),
                    SizedBox(
                      width: _textWidth,
                      child: Center(child: _buildOffset()),
                    ),
                    _buildArrow(AppIcons.arrowRight, -subtitleStep),
                    _buildArrow(AppIcons.forward, -heldSubtitleStep),
                  ],
                )
              else
                _buildOffset(),
              Text(t('subtitle_timing_help'), style: TextStyles.small),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildOffset() => Observe(
    playback.subtitleOffset,
    builder: (context, offset) => Text(describeSubtitleOffset(offset), style: TextStyles.heading),
  );

  Widget _buildArrow(IconData icon, Duration step) => Semantics(
    button: true,
    label: describeSubtitleOffset(step),
    child: Pressable(
      onPress: () => _move(step),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: const BoxDecoration(color: Palette.surfaceRaised, shape: BoxShape.circle),
        child: Icon(icon, size: 24, color: Palette.text),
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
