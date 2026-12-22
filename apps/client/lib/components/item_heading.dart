import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../format.dart';
import '../theme.dart';
import 'artwork_image.dart';

/// Title, facts and summary of one item.
class ItemHeading extends StatelessWidget {
  const ItemHeading({super.key, required this.item, this.summaryLines = 2, this.hasLogo = false});

  final BaseItemDto item;
  final int summaryLines;
  final bool hasLogo;

  @override
  Widget build(BuildContext context) {
    final isEpisode = item.type == BaseItemKind.episode;
    final facts = formatFacts(item);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasLogo && item.logo != null)
          SizedBox(
            height: 110,
            width: 400,
            child: Image(
              image: artworkProvider(context, item.logo!, 400),
              fit: BoxFit.contain,
              alignment: AlignmentDirectional.bottomStart,
              semanticLabel: item.name,
              errorBuilder: (_, _, _) => _title(isEpisode),
            ),
          )
        else
          _title(isEpisode),
        if (isEpisode && item.name != null) ...[
          const SizedBox(height: 4),
          Text(item.name!, style: TextStyles.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 12),
        if (facts.isNotEmpty) Text(facts.join('   '), style: TextStyles.small.copyWith(fontSize: 17)),
        if (item.overview case final String overview when overview.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(overview, style: TextStyles.body, maxLines: summaryLines, overflow: TextOverflow.ellipsis),
        ],
      ],
    );
  }

  Widget _title(bool isEpisode) => Text(
    (isEpisode ? item.seriesName : null) ?? item.name ?? '',
    style: TextStyles.display,
    maxLines: hasLogo ? 2 : 1,
    overflow: TextOverflow.ellipsis,
  );
}
