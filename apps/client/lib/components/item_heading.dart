import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../format.dart';
import '../scope.dart';
import '../theme.dart';
import 'facts_line.dart';

/// Title, facts and summary of one item.
class ItemHeading extends StatelessWidget {
  /// As much of it as there is room for.
  const ItemHeading({super.key, required this.item}) : facts = null, hasOverview = true, _isWhole = false;

  /// As high as it has to be, for a page that scrolls.
  const ItemHeading.whole({super.key, required this.item, required this.facts, required this.hasOverview})
    : _isWhole = true;

  static const _overviewLines = 2;
  static const _overviewSpace = 10.0;

  final BaseItemDto item;

  /// All that is known, unless told otherwise.
  final List<ShortFact>? facts;
  final bool hasOverview;
  final bool _isWhole;

  @override
  Widget build(BuildContext context) {
    final isEpisode = item.type == BaseItemKind.episode;
    final second = isEpisode
        ? item.name
        : item.isMusic
        ? [item.artistLine, if (item.isSong) ?item.album].where((part) => part.isNotEmpty).join('  ·  ')
        : item.episodeTitle;
    final facts =
        this.facts ??
        [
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
          maxLines: _isWhole ? 2 : 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (second != null && second.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(second, style: TextStyles.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 12),
        if (facts.isNotEmpty) FactsLine(facts: facts),
        if (item.overview case final String overview when hasOverview && overview.isNotEmpty)
          if (_isWhole)
            _overview(context, overview, double.infinity)
          else
            Flexible(
              child: LayoutBuilder(
                builder: (context, constraints) => _overview(context, overview, constraints.maxHeight),
              ),
            ),
      ],
    );
  }

  /// As much of it as there is room for.
  Widget _overview(BuildContext context, String overview, double height) {
    final style = TextStyles.body;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    final lines = min(_overviewLines, (height - _overviewSpace) / line).floor();
    return lines < 1
        ? const SizedBox()
        : Padding(
            padding: const EdgeInsets.only(top: _overviewSpace),
            child: Text(overview, style: style, maxLines: lines, overflow: TextOverflow.ellipsis),
          );
  }
}
