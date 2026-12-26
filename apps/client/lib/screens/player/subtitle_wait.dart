import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/room.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../theme.dart';

/// Says, where the subtitles are going to be, that the server still gets them out of the film. For most films they come
/// before that is worth a word. For large ones it takes minutes, and nobody wants to look at it for so long: after a while
/// it is only there together with the controls.
class SubtitleWait extends StatefulWidget {
  const SubtitleWait({
    super.key,
    required this.measure,
    required this.insets,
    required this.hasControls,
    required this.canDrawIn,
  });

  /// How long somebody has waited by now, see [Playback.subtitlesWaited].
  final Duration Function() measure;

  /// Room taken by whatever else is over the picture.
  final EdgeInsets insets;
  final bool hasControls;

  /// Whether the server can draw them in instead, see [Playback.canDrawInSubtitles].
  final bool canDrawIn;

  @override
  State<SubtitleWait> createState() => _SubtitleWaitState();
}

class _SubtitleWaitState extends State<SubtitleWait> {
  static const _aloneFor = Duration(seconds: 30);
  static const _width = 520.0;
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = widget.measure();
    if (elapsed < subtitlePatience || elapsed > _aloneFor && !widget.hasControls) {
      return const SizedBox.shrink();
    }

    final isTight = Room.of(context).isTight;
    final margin = isTight ? 12.0 : 46.0;
    final outlook = widget.canDrawIn && elapsed >= busyServerDelay
        ? t('player_notice_draw_in_subtitles')
        : t('player_subtitles_come');
    return IgnorePointer(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          widget.insets.left + margin,
          margin,
          widget.insets.right + margin,
          max(widget.insets.bottom, margin),
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Semantics(
            liveRegion: true,
            label: '${t('player_subtitles_wait')}. $outlook',
            excludeSemantics: true,
            child: Container(
              constraints: const BoxConstraints(maxWidth: _width),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Text(
                    t('player_subtitles_wait'),
                    style: isTight ? TextStyles.small.copyWith(color: Palette.text) : TextStyles.label,
                    textAlign: TextAlign.center,
                  ),
                  Text(
                    '${t('player_subtitles_so_far', {'time': formatClock(elapsed)})}. $outlook',
                    style: TextStyles.small,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
