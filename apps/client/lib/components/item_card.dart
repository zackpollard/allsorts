import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../screens/live_tv/live_tv_texts.dart';
import '../theme.dart';
import 'artwork_image.dart';
import 'focus_frame.dart';
import 'kept.dart';
import 'picture_card.dart';
import 'request_mark.dart';
import 'room.dart';

enum CardShape {
  poster,
  wide,
  square,
  portrait,

  /// For artists of music.
  round;

  /// Of the picture on a card in a row.
  Size sizeIn(Room room) => switch (this) {
    poster => room.poster,
    wide => room.wide,
    square || round => room.square,
    portrait => room.portrait,
  };

  /// How many cards of a grid go side by side on this screen, and how large their pictures are. Where there is little
  /// room they take all of it, because what is left at the end of each row would look like a mistake.
  ({int columns, Size card}) gridOn(BuildContext context) {
    final room = Room.of(context);
    final card = sizeIn(room);
    final gap = room.cardGap;
    final width = MediaQuery.sizeOf(context).width - Room.marginsOf(context).horizontal + gap;
    final fitting = width / (card.width + gap);
    if (room.isAmple) {
      return (columns: fitting.floor(), card: card);
    }

    // Two large cards on a phone show less than three that are a little smaller.
    final columns = max(1, room.isTight ? fitting.round() : fitting.floor());
    return (columns: columns, card: card * ((width / columns - gap) / card.width));
  }
}

/// One film, episode, series or folder in a shelf or grid.
class ItemCard extends StatelessWidget {
  const ItemCard({
    super.key,
    required this.item,
    required this.shape,
    required this.isFocused,
    required this.size,
    this.caption = captionAnywhere,
    this.artwork,
    this.onPlay,
    this.hasTitle = true,
    this.isCountingNew = false,
    this.isChosen,
  });

  final BaseItemDto item;
  final CardShape shape;

  /// Of the picture.
  final Size size;
  final bool isFocused;
  final Captioner caption;
  final bool hasTitle;

  /// Shows how many new episodes or songs the card stands for, rather than how many are left to watch.
  final bool isCountingNew;

  /// Picks another picture than the one that goes with [shape].
  final ArtworkPicker? artwork;

  /// See [PictureCard.onPlay].
  final VoidCallback? onPlay;

  /// See [PictureCard.isChosen].
  final bool? isChosen;

  Caption _caption(DateTime? now) => now == null
      ? caption(item)
      : (title: item.name ?? '', detail: _join([formatAiring(item, now: now), item.channelName]));

  /// Genres of music seldom have a picture, so their name becomes one.
  bool get _isNamePicture => item.type == BaseItemKind.musicGenre && item.poster == null;

  /// A press in a grid is about two of its cards, and building all the others with them is too much for a TV.
  @override
  Widget build(BuildContext context) {
    final now = item.isProgramme || item.isRecordingNow ? SessionScope.of(context).liveTv.now() : null;
    final caption = _caption(now);
    // The time itself is another one with every press, and rows of what is on are only renewed every minute.
    final minute = now == null ? null : now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute;
    final isUnaired = item.isMissing && item.isUnaired(ServicesScope.of(context).now());
    return Kept(
      looks: (
        item,
        shape,
        size,
        isFocused,
        hasTitle,
        isCountingNew,
        caption,
        artwork,
        minute,
        isUnaired,
        onPlay != null,
        isChosen,
      ),
      builder: () => _card(caption),
    );
  }

  Widget _card(Caption caption) {
    final (:title, :detail) = caption;
    return PictureCard(
      size: size,
      title: title,
      detail: detail,
      onPlay: onPlay,
      hasTitle: hasTitle && !_isNamePicture,
      isFocused: isFocused,
      isRound: shape == CardShape.round,
      isChosen: isChosen,
      picture: _isNamePicture
          ? _NamePicture(item.name ?? '')
          : ItemPicture(
              item: item,
              artwork: artwork != null ? artwork!(item) : (shape == CardShape.wide ? item.wide : item.poster),
              width: size.width,
              // A person's name fits only below.
              name: item.type == BaseItemKind.person || shape == CardShape.round ? null : item.name,
              isCountingNew: isCountingNew,
            ),
    );
  }
}

/// The picture of an item, with marks for how far it was watched and what else is worth knowing.
class ItemPicture extends StatelessWidget {
  const ItemPicture({
    super.key,
    required this.item,
    required this.artwork,
    required this.width,
    this.name,
    this.isCountingNew = false,
  });

  final BaseItemDto item;
  final Artwork? artwork;
  final double width;

  /// Stands in for a missing picture.
  final String? name;

  /// See [ItemCard.isCountingNew].
  final bool isCountingNew;

  Widget? _markIn(BuildContext context) {
    if (item.timerId != null || item.seriesTimerId != null || item.isRecordingNow) {
      return Icon(AppIcons.record, size: 22, color: Palette.recording, semanticLabel: _tellPlan(context));
    }

    if (isCountingNew) {
      return (item.childCount ?? 0) > 1 ? _Count(item.childCount!, isNew: true) : null;
    }

    // Of music everything is played sooner or later, so it says nothing there.
    if (item.isMusic) {
      return null;
    }

    if (item.isPlayed) {
      return _WatchedMark(word: t(item.isBook ? 'finished' : 'watched'));
    }

    return item.unplayedCount > 0 ? _Count(item.unplayedCount) : null;
  }

  /// What the mark of a recording says to a screen reader.
  String? _tellPlan(BuildContext context) => switch (Programme.of(item)) {
    _ when item.isRecordingNow => t('recording_now'),
    final Programme programme => describePlan(programme, now: SessionScope.of(context).liveTv.now()),
    null => t('recording_will'),
  };

  double? _progress(BuildContext context) => item.isProgramme || item.isRecordingNow
      ? item.airingProgress(SessionScope.of(context).liveTv.now())
      : item.progress;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // The name is beside it as well, wherever it stands.
      ExcludeSemantics(
        child: ArtworkImage(
          artwork: artwork,
          width: width,
          name: name,
          icon: iconOf(item),
          isWhole: item.type == BaseItemKind.tvChannel,
          isCard: item.type != BaseItemKind.tvChannel,
        ),
      ),
      if (item.isOutside)
        Positioned.fill(child: RequestMark(item: item))
      else if (_markIn(context) case final Widget mark)
        PositionedDirectional(top: 8, end: 8, child: mark),
      if (item.isMissing)
        PositionedDirectional(
          top: 8,
          start: 8,
          child: _Tag(t(item.isUnaired(ServicesScope.of(context).now()) ? 'unaired' : 'missing')),
        ),
      if (_progress(context) case final double progress)
        Positioned(left: 8, right: 8, bottom: 8, child: ProgressLine(progress: progress)),
    ],
  );
}

class _NamePicture extends StatelessWidget {
  const _NamePicture(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Container(
    color: Palette.people[name.codeUnits.fold(0, (sum, unit) => sum + unit) % Palette.people.length],
    padding: const EdgeInsets.all(18),
    alignment: AlignmentDirectional.bottomStart,
    child: Text(name, style: TextStyles.heading, maxLines: 3, overflow: TextOverflow.ellipsis),
  );
}

/// Holds the place of a card that is still loading.
class EmptyCard extends StatelessWidget {
  const EmptyCard({super.key, required this.shape, required this.size, this.isFocused = false});

  final CardShape shape;
  final Size size;
  final bool isFocused;

  @override
  Widget build(BuildContext context) {
    final radius = shape == CardShape.round ? size.width / 2 : Sizes.radius;
    return FocusFrame(
      isFocused: isFocused,
      radius: radius,
      child: Container(
        width: size.width,
        height: size.height,
        decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(radius)),
      ),
    );
  }
}

/// Stands for an item without a picture.
IconData iconOf(BaseItemDto item) => switch (item.collectionType) {
  CollectionType.movies => AppIcons.movie,
  CollectionType.tvshows || CollectionType.livetv => AppIcons.liveTv,
  CollectionType.boxsets => AppIcons.collection,
  CollectionType.playlists => AppIcons.queue,
  CollectionType.music || CollectionType.musicvideos => AppIcons.music,
  CollectionType.books => AppIcons.book,
  CollectionType.homevideos || CollectionType.photos => AppIcons.photo,
  _ => switch (item.type) {
    BaseItemKind.collectionFolder || BaseItemKind.userView || BaseItemKind.folder => AppIcons.folder,
    BaseItemKind.boxSet => AppIcons.collection,
    BaseItemKind.playlist => AppIcons.queue,
    BaseItemKind.person || BaseItemKind.musicArtist => AppIcons.person,
    BaseItemKind.musicAlbum => AppIcons.album,
    BaseItemKind.audio => AppIcons.music,
    BaseItemKind.book || BaseItemKind.audioBook => AppIcons.book,
    BaseItemKind.photo || BaseItemKind.photoAlbum => AppIcons.photo,
    BaseItemKind.tvChannel || BaseItemKind.program || BaseItemKind.recording => AppIcons.liveTv,
    _ => AppIcons.movie,
  },
};

typedef Caption = ({String title, String? detail});
typedef Captioner = Caption Function(BaseItemDto item);
typedef ArtworkPicker = Artwork? Function(BaseItemDto item);

/// Says which series an episode is from.
Caption captionAnywhere(BaseItemDto item) {
  final name = item.name ?? '';
  return switch (item.type) {
    BaseItemKind.episode => (title: item.seriesName ?? name, detail: _join([item.episodeCode, item.name])),
    BaseItemKind.musicVideo => (title: name, detail: item.albumArtist ?? item.artists.firstOrNull),
    BaseItemKind.book ||
    BaseItemKind.audioBook => (title: name, detail: item.wholeName ?? item.albumArtist ?? item.years),
    BaseItemKind.tvChannel => (title: name, detail: item.channelNumber),
    _ when item.isMusic => (title: name, detail: item.artistLine.isEmpty ? null : item.artistLine),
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
  const _WatchedMark({required this.word});

  /// Only to be heard.
  final String word;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
    child: Icon(AppIcons.watched, size: 24, color: Palette.accent, semanticLabel: word),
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
      // Without it, it would end where the progress does, and not say how much is left.
      width: double.infinity,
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
