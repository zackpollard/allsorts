import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/item_card.dart';
import '../components/observe.dart';
import '../constants.dart';
import '../format.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';
import 'player/timeline.dart';
import 'unnoted.dart';

/// Title, timeline and buttons over the video.
class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.item,
    required this.player,
    required this.scrubber,
    required this.actions,
    required this.timelineNode,
    required this.buttonsNode,
    required this.isReady,
    this.heading,
    this.programme,
    this.line,
  });

  /// Room they take at the bottom of the screen.
  static const height = 230.0;
  static const _timelineRoom = 42.0;
  static const _buttonsRoom = 45.0;

  final BaseItemDto item;
  final QueuePlayer player;
  final Scrubber scrubber;
  final List<RowAction> actions;
  final FocusNode timelineNode;
  final FocusNode buttonsNode;

  /// Until then there is only a title to show.
  final bool isReady;

  /// Stands where the title does otherwise.
  final Widget? heading;

  /// See [Timeline.programme].
  final ProgrammeTimes? programme;

  /// Stands where the timeline does while there is none.
  final Widget? line;

  @override
  Widget build(BuildContext context) => Align(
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
          // The preview above the timeline takes its place.
          Observe(
            scrubber.target,
            builder: (context, target) => Visibility.maintain(visible: target == null, child: _buildTitle()),
          ),
          SizedBox(
            height: _timelineRoom,
            child: isReady && player.canSeek
                ? Timeline(player: player, scrubber: scrubber, focusNode: timelineNode, programme: programme)
                : line,
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: _buttonsRoom,
            child: isReady ? ButtonRow(focusNode: buttonsNode, actions: actions, isQuiet: true) : null,
          ),
        ],
      ),
    ),
  );

  Widget _buildTitle() => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    spacing: 24,
    children: [
      Expanded(child: heading ?? _buildName()),
      const UnnotedSign(padding: EdgeInsets.only(bottom: 10)),
      if (isReady) _Clock(playback: player.playback),
    ],
  );

  Widget _buildName() {
    final (:title, :detail) = captionAnywhere(item);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        if (item.episodeCode case final String code)
          Text(detail ?? code, style: TextStyles.body, maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// The time now, and when the video will be over.
class _Clock extends StatefulWidget {
  const _Clock({required this.playback});

  final Playback playback;

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  late final Timer _refresh;

  @override
  void initState() {
    super.initState();
    // The end moves away while the video is paused, when nothing else changes.
    _refresh = Timer.periodic(clockRefresh, (_) => setState(() {}));
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Observe(
    widget.playback.position,
    builder: (context, position) {
      final state = widget.playback.state.value;
      final now = ServicesScope.of(context).now();
      final left = state.isLive
          ? Duration.zero
          : TimelineSpan.of(widget.playback, now: SessionScope.of(context).liveTv.now()).end - position;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          [
            formatTime(now),
            if (left > Duration.zero) t('ends_at', {'time': formatTime(now.add(left * (1 / state.speed)))}),
          ].join('   '),
          style: TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      );
    },
  );
}
