import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/button_row.dart';
import '../components/item_card.dart';
import '../components/observe.dart';
import '../format.dart';
import '../icons.dart';
import '../theme.dart';

/// Title, timeline and buttons over the video.
class PlayerControls extends StatelessWidget {
  const PlayerControls({super.key, required this.playback, required this.actions, required this.focusNode});

  final Playback playback;
  final List<RowAction> actions;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final state = playback.state.value;
    final item = state.item!;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        padding: const EdgeInsets.fromLTRB(Sizes.gutter, 90, Sizes.gutter, 34),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Palette.clear, Palette.scrim],
            stops: [0, 0.55],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(captionAnywhere(item).title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (item.episodeCode != null) Text(captionAnywhere(item).detail!, style: TextStyles.body),
            const SizedBox(height: 16),
            Observe(
              playback.position,
              builder: (context, position) => _Timeline(state: state, position: position),
            ),
            const SizedBox(height: 16),
            ButtonRow(focusNode: focusNode, actions: actions, isQuiet: true),
          ],
        ),
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.state, required this.position});

  final PlaybackState state;
  final Duration position;

  @override
  Widget build(BuildContext context) {
    final duration = state.duration;
    final left = duration - position;
    final progress = duration == Duration.zero ? 0.0 : position.inMilliseconds / duration.inMilliseconds;
    final style = TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Row(
      spacing: 18,
      children: [
        Icon(state.phase == PlaybackPhase.paused ? AppIcons.pause : AppIcons.play, size: 26, color: Palette.text),
        SizedBox(width: 74, child: Text(formatClock(position), style: style)),
        Expanded(child: ProgressLine(progress: progress.clamp(0, 1), height: 7)),
        SizedBox(
          width: 82,
          child: Text(
            duration == Duration.zero ? '' : '-${formatClock(left.isNegative ? Duration.zero : left)}',
            style: style,
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }
}
