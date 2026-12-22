import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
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
    this.hasTitle = true,
    this.isCountingNew = false,
  });

  static const labelHeight = 54.0;

  final BaseItemDto item;
  final CardShape shape;
  final bool isFocused;
  final Captioner caption;
  final bool hasTitle;

  /// Shows how many new episodes or songs the card stands for, rather than how many are left to watch.
  final bool isCountingNew;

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
            child: SizedBox.fromSize(size: shape.size, child: _picture(context)),
          ),
          if (hasTitle) ..._title(caption(item)),
        ],
      ),
    ),
  );

  List<Widget> _title(Caption caption) => [
    const SizedBox(height: 12),
    Text(
      caption.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyles.small.copyWith(color: isFocused ? Palette.text : Palette.textMuted),
    ),
    if (caption.detail case final String detail)
      Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.small.copyWith(fontSize: 13)),
  ];

  Widget? get _mark {
    if (item.timerId != null || item.seriesTimerId != null) {
      return const Icon(AppIcons.record, size: 22, color: Palette.recording);
    }

    if (isCountingNew) {
      return (item.childCount ?? 0) > 1 ? _Count(item.childCount!, isNew: true) : null;
    }

    if (item.isPlayed) {
      return const _WatchedMark();
    }

    return item.unplayedCount > 0 ? _Count(item.unplayedCount) : null;
  }

  static DateTime _now(BuildContext context) => ServicesScope.of(context).now();

  double? _progress(BuildContext context) =>
      item.type == BaseItemKind.liveTvProgram ? item.airingProgress(_now(context)) : item.progress;

  bool _isUnaired(BuildContext context) => item.premiereDate?.isAfter(_now(context)) ?? false;

  Widget _picture(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(Sizes.radius),
    child: Stack(
      fit: StackFit.expand,
      children: [
        ArtworkImage(
          artwork: artwork != null ? artwork!(item) : (shape == CardShape.wide ? item.wide : item.poster),
          width: shape.size.width,
          name: item.name,
          icon: iconFor(item.type),
        ),
        if (_mark case final Widget mark) PositionedDirectional(top: 8, end: 8, child: mark),
        if (item.isMissing)
          PositionedDirectional(top: 8, start: 8, child: _Tag(t(_isUnaired(context) ? 'unaired' : 'missing'))),
        if (_progress(context) case final double progress)
          Positioned(left: 8, right: 8, bottom: 8, child: ProgressLine(progress: progress)),
      ],
    ),
  );
}

/// Holds the place of a card that is still loading.
class EmptyCard extends StatelessWidget {
  const EmptyCard({super.key, required this.shape, this.isFocused = false});

  final CardShape shape;
  final bool isFocused;

  @override
  Widget build(BuildContext context) => FocusFrame(
    isFocused: isFocused,
    child: Container(
      width: shape.size.width,
      height: shape.size.height,
      decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
    ),
  );
}

IconData iconFor(BaseItemKind? kind) => switch (kind) {
  BaseItemKind.collectionFolder || BaseItemKind.userView || BaseItemKind.folder => AppIcons.folder,
  BaseItemKind.boxSet => AppIcons.collection,
  BaseItemKind.playlist => AppIcons.queue,
  BaseItemKind.person || BaseItemKind.musicArtist => AppIcons.person,
  BaseItemKind.musicAlbum => AppIcons.album,
  BaseItemKind.audio => AppIcons.music,
  BaseItemKind.book || BaseItemKind.audioBook => AppIcons.book,
  BaseItemKind.photo || BaseItemKind.photoAlbum => AppIcons.photo,
  BaseItemKind.liveTvChannel || BaseItemKind.liveTvProgram || BaseItemKind.tvChannel => AppIcons.liveTv,
  _ => AppIcons.movie,
};

typedef Caption = ({String title, String? detail});
typedef Captioner = Caption Function(BaseItemDto item);
typedef ArtworkPicker = Artwork? Function(BaseItemDto item);

/// Says which series an episode is from.
Caption captionAnywhere(BaseItemDto item) {
  final name = item.name ?? '';
  return switch (item.type) {
    BaseItemKind.episode => (title: item.seriesName ?? name, detail: _join([item.episodeCode, item.name])),
    BaseItemKind.liveTvProgram => (title: name, detail: item.channelName),
    BaseItemKind.musicAlbum ||
    BaseItemKind.audio ||
    BaseItemKind.musicVideo => (title: name, detail: item.albumArtist ?? item.artists.firstOrNull),
    _ => (title: name, detail: _join([item.years, _versions(item)])),
  };
}

String? _versions(BaseItemDto item) {
  final count = item.mediaSourceCount ?? 1;
  return count > 1 ? t('versions', {'count': count}) : null;
}

String? _join(List<String?> facts) => facts.nonNulls.isEmpty ? null : facts.nonNulls.join(' · ');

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

/// A number too large to fit says no more than that there are many.
class _Count extends StatelessWidget {
  const _Count(this.count, {this.isNew = false});

  static const _most = 99;

  final int count;
  final bool isNew;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 26),
    height: 26,
    padding: const EdgeInsets.symmetric(horizontal: 7),
    alignment: Alignment.center,
    decoration: BoxDecoration(color: isNew ? Palette.accent : Palette.scrim, borderRadius: BorderRadius.circular(13)),
    child: Text(
      count > _most ? '$_most+' : '$count',
      style: TextStyles.small.copyWith(
        color: isNew ? Palette.onFocus : Palette.text,
        fontWeight: FontWeight.w700,
        height: 1,
      ),
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius / 2)),
    child: Text(text, style: TextStyles.small.copyWith(fontSize: 13, color: Palette.text)),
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
