import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/channel_logo.dart';
import '../../components/room.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../player_controls.dart';
import 'live_tv_texts.dart';
import 'on_channel.dart';
import 'programme_rows.dart';

/// The controls over a channel: which one it is, what is on and what comes next.
///
/// Also there before the first picture, because that can take a while.
class LiveControls extends StatelessWidget {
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
  Widget build(BuildContext context) => OnChannel(
    scrubber: scrubber,
    builder: (context, moment) {
      final ChannelMoment(:channel, :now, :next, :programme, :times, :time) = moment;
      return PlayerControls(
        item: channel,
        player: SessionScope.of(context).player,
        scrubber: scrubber,
        timelineNode: timelineNode,
        buttonsNode: buttonsNode,
        actions: actionsFor(programme),
        isReady: isReady,
        programme: times,
        heading: _Heading(channel: channel, now: now, next: next),
        line: programme == null ? null : ProgrammeLine(programme: programme, time: time),
      );
    },
  );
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
