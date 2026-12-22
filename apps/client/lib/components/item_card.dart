import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../format.dart';
import '../icons.dart';
import '../theme.dart';
import 'artwork_image.dart';
import 'focus_frame.dart';

enum CardShape {
  poster(Sizes.poster, columns: 7),
  wide(Sizes.wide, columns: 4),
  square(Sizes.square, columns: 6);

  const CardShape(this.size, {required this.columns});

  final Size size;

  /// How many fit across the screen.
  final int columns;

  double get heightWithLabel => size.height + ItemCard.labelHeight;
}

/// One film, episode, series or folder in a shelf or grid.
class ItemCard extends StatelessWidget {
  const ItemCard({
    super.key,
    required this.item,
    required this.shape,
    required this.isFocused,
    this.caption = captionAnywhere,
    this.artwork,
  });

  static const labelHeight = 54.0;

  final BaseItemDto item;
  final CardShape shape;
  final bool isFocused;
  final Captioner caption;

  /// Picks another picture than the one that goes with [shape].
  final ArtworkPicker? artwork;

  @override
  Widget build(BuildContext context) => Semantics(
    label: item.name,
    selected: isFocused,
    child: SizedBox(
      width: shape.size.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FocusFrame(
            isFocused: isFocused,
            child: SizedBox.fromSize(size: shape.size, child: _picture()),
          ),
          const SizedBox(height: 12),
          Text(
            caption(item).title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyles.small.copyWith(color: isFocused ? Palette.text : Palette.textMuted),
          ),
          if (caption(item).detail case final String detail)
            Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.small.copyWith(fontSize: 13)),
        ],
      ),
    ),
  );

  Widget _picture() => ClipRRect(
    borderRadius: BorderRadius.circular(Sizes.radius),
    child: Stack(
      fit: StackFit.expand,
      children: [
        ArtworkImage(
          artwork: artwork != null ? artwork!(item) : (shape == CardShape.wide ? item.wide : item.poster),
          width: shape.size.width,
          name: item.name,
          icon: item.isContainer ? AppIcons.folder : AppIcons.movie,
        ),
        if (item.isPlayed) const PositionedDirectional(top: 8, end: 8, child: _WatchedMark()),
        if (item.progress case final double progress)
          Positioned(left: 8, right: 8, bottom: 8, child: ProgressLine(progress: progress)),
      ],
    ),
  );
}

typedef Caption = ({String title, String? detail});
typedef Captioner = Caption Function(BaseItemDto item);
typedef ArtworkPicker = Artwork? Function(BaseItemDto item);

/// Says which series an episode is from.
Caption captionAnywhere(BaseItemDto item) => item.type == BaseItemKind.episode
    ? (title: item.seriesName ?? item.name ?? '', detail: [?item.episodeCode, ?item.name].join(' · '))
    : (title: item.name ?? '', detail: item.productionYear?.toString());

/// For an episode among others of the same series.
Caption captionInSeries(BaseItemDto item) => (
  title: item.name ?? '',
  detail: [?item.episodeCode, if (item.runtime case final Duration runtime) formatRuntime(runtime)].join(' · '),
);

class _WatchedMark extends StatelessWidget {
  const _WatchedMark();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
    child: Icon(AppIcons.watched, size: 24, color: Palette.accent),
  );
}

class ProgressLine extends StatelessWidget {
  const ProgressLine({super.key, required this.progress, this.height = 5});

  final double progress;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(height / 2),
    child: SizedBox(
      height: height,
      child: ColoredBox(
        color: const Color(0x99FFFFFF),
        child: FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: progress,
          child: const ColoredBox(color: Palette.accent),
        ),
      ),
    ),
  );
}
