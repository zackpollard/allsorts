import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../format.dart';
import '../scope.dart';
import '../theme.dart';
import 'facts_line.dart';

/// Title, facts and summary of one item.
class ItemHeading extends StatelessWidget {
  const ItemHeading({super.key, required this.item});

  final BaseItemDto item;

  @override
  Widget build(BuildContext context) {
    final isEpisode = item.type == BaseItemKind.episode;
    final second = isEpisode
        ? item.name
        : item.isMusic
        ? [item.artistLine, if (item.isSong) ?item.album].where((part) => part.isNotEmpty).join('  ·  ')
        : item.episodeTitle;
    final facts = [
      if (item.type == BaseItemKind.program) ...[
        if (formatAiring(item, now: SessionScope.of(context).liveTv.now()) case final String time) ShortFact(time),
        if (item.channelName case final String channel) ShortFact(channel),
      ],
      ...formatFacts(item),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          (isEpisode ? item.seriesName : null) ?? item.name ?? '',
          style: TextStyles.display,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (second != null && second.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(second, style: TextStyles.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 12),
        if (facts.isNotEmpty) FactsLine(facts: facts),
        if (item.overview case final String overview when overview.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(overview, style: TextStyles.body, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ],
    );
  }
}
