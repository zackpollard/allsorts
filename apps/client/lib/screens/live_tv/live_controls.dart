import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/channel_logo.dart';
import '../../components/item_card.dart';
import '../../components/room.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../player_controls.dart';
import 'live_tv_texts.dart';
import 'programme_rows.dart';

/// The controls over a channel: which one it is, what is on and what comes next.
///
/// Also there before the first picture, because that can take a while.
class LiveControls extends StatefulWidget {
  const LiveControls({
    super.key,
    required this.scrubber,
    required this.timelineNode,
    required this.buttonsNode,
    required this.actionsFor,
    required this.isReady,
  });

  /// Room they take at the bottom of the screen.
  static const height = PlayerControls.height + 56;

  /// The same without the shade above their words, in a room that is low.
  static const _lowHeight = 214.0;

  static double heightIn(Room room) => room.isLow ? _lowHeight : height;

  final Scrubber scrubber;
  final FocusNode timelineNode;
  final FocusNode buttonsNode;
  final List<RowAction> Function(Programme? programme) actionsFor;

  /// Whether the picture of this channel is there.
  final bool isReady;

  @override
  State<LiveControls> createState() => _LiveControlsState();
}

class _LiveControlsState extends State<LiveControls> {
  late final Session _session = SessionScope.of(context);
  late final LiveWatch _watch = _session.watch;
  late final Guide _guide = _session.guide;
  late final List<void Function()> _stops;
  late final Timer _clock;

  /// The time that belongs to what is on the screen, or to the mark while it is being moved.
  DateTime get _time => switch (widget.scrubber.target.value) {
    final Duration target => _watch.timeOf(target),
    null => _watch.shownAt,
  };

  @override
  void initState() {
    super.initState();
    _stops = [
      _watch.channel.listen((_) => _refresh()),
      _guide.revision.listen((_) => _refresh()),
      widget.scrubber.target.listen((_) => _refresh()),
    ];
    _clock = Timer.periodic(guideTick, (_) => _refresh());
    _load();
  }

  @override
  void dispose() {
    _clock.cancel();
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  void _refresh() {
    setState(() {});
    _load();
  }

  void _load() {
    if (_watch.channel.value case final BaseItemDto channel) {
      unawaited(_guide.loadNext([channel.id!], _time));
    }
  }

  @override
  Widget build(BuildContext context) {
    final channel = _watch.channel.value;
    if (channel == null) {
      return const SizedBox();
    }

    final time = _time;
    final (:now, :next) = _guide.lookAt(channel.id!, time);
    final programme = now.programme;
    return PlayerControls(
      item: channel,
      player: _session.player,
      scrubber: widget.scrubber,
      timelineNode: widget.timelineNode,
      buttonsNode: widget.buttonsNode,
      actions: widget.actionsFor(programme),
      isReady: widget.isReady,
      programme: programme == null ? null : (start: programme.start.toLocal(), end: programme.end.toLocal()),
      heading: _Heading(channel: channel, now: now, next: next),
      line: programme == null ? null : _Line(programme: programme, time: time),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.channel, required this.now, required this.next});

  final BaseItemDto channel;
  final GuideCell now;
  final Programme? next;

  @override
  Widget build(BuildContext context) {
    final programme = now.programme;
    final badge = programme == null ? null : badgeOf(programme, SessionScope.of(context).liveTv.settings);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: 14,
          children: [
            Flexible(
              child: Text(
                [?channel.channelNumber, channel.name ?? ''].join('   '),
                style: TextStyles.heading,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (channel.channelLogo != null)
              ChannelLogo(
                logo: channel.channelLogo,
                name: '',
                size: const Size(76, 40),
                alignment: AlignmentDirectional.centerStart,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          spacing: 14,
          children: [
            Flexible(
              child: Text(
                programme?.name ?? (now.isLoaded ? t('no_guide') : ''),
                style: programme == null ? TextStyles.body : TextStyles.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (programme != null && programme.plan != RecordingPlan.none) PlanMark(plan: programme.plan),
          ],
        ),
        Text(
          [
            ?badge,
            if (programme != null) ?episodeOf(programme),
            if (next case final Programme next)
              t('next_at', {'time': formatTime(next.start.toLocal()), 'name': next.name}),
          ].join('   '),
          style: TextStyles.small,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// How far the programme is, where there is nothing to move along.
class _Line extends StatelessWidget {
  const _Line({required this.programme, required this.time});

  final Programme programme;
  final DateTime time;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 18,
    children: [
      Text(formatTime(programme.start.toLocal()), style: TextStyles.label),
      Expanded(child: ProgressLine(progress: programme.progressAt(time), height: 7)),
      Text(formatTime(programme.end.toLocal()), style: TextStyles.label),
    ],
  );
}
