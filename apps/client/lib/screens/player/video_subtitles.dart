import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../scope.dart';
import 'pgs_view.dart';
import 'styled_view.dart';
import 'subtitle_view.dart';

/// The subtitles that are on, of whatever kind they are, over all of the picture.
class VideoSubtitles extends StatelessWidget {
  const VideoSubtitles({super.key, required this.playback, required this.insets, required this.isSmallerWithPicture});

  final Playback playback;

  /// See [SubtitleView.insets].
  final EdgeInsets insets;

  /// See [SubtitleView.isSmallerWithPicture].
  final bool isSmallerWithPicture;

  @override
  Widget build(BuildContext context) {
    final shape = ServicesScope.of(context).preferences.pictureShape;
    final source = playback.state.value.source;
    return Stack(
      fit: StackFit.expand,
      children: [
        Observe(
          playback.subtitle,
          builder: (context, text) => SubtitleView(
            text: text,
            preferences: SessionScope.of(context).preferences,
            insets: insets,
            isSmallerWithPicture: isSmallerWithPicture,
          ),
        ),
        ObserveAll(
          [playback.subtitlePictures, shape],
          builder: (context) =>
              PgsView(cue: playback.subtitlePictures.value, source: source, shape: shape.value, insets: insets),
        ),
        Observe(
          playback.styledSubtitles,
          builder: (context, subtitles) => switch (subtitles) {
            null => const SizedBox.shrink(),
            // Each new position is a frame for the device to draw over the video, so only these subtitles follow it.
            final StyledSubtitles subtitles => ObserveAll(
              [playback.position, playback.subtitleOffset, shape],
              builder: (context) => StyledView(
                subtitles: subtitles,
                clock: playback.clock,
                offset: playback.subtitleOffset.value,
                source: source,
                shape: shape.value,
                insets: insets,
              ),
            ),
          },
        ),
      ],
    );
  }
}
