import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/picture_card.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';

/// A row of items on a page about something else. Select opens one, unless told otherwise, and so does its name: a wide
/// picture plays it for a mouse and a finger.
Section itemSection(
  BuildContext context, {
  required String id,
  required String title,
  required List<BaseItemDto> items,
  CardShape shape = CardShape.poster,
  Captioner caption = captionAnywhere,
  ValueChanged<BaseItemDto>? onSelect,
  List<ItemAction> Function(BaseItemDto item)? special,
  VoidCallback? onShowAll,
  int initialIndex = 0,
}) => Section(
  id: id,
  height: ShelfRow.heightFor(context, shape),
  builder: (node, {required isAutofocused}) => ShelfRow(
    title: title,
    items: items,
    shape: shape,
    caption: caption,
    focusNode: node,
    onShowAll: onShowAll,
    initialIndex: initialIndex,
    onSelect: onSelect ?? (item) => openItem(context, item),
    onPlay: (item) => playWithKey(context, item),
    playerOf: shape == CardShape.wide && onSelect == null ? (item) => pressToPlay(context, item) : null,
    onHold: (item) => unawaited(showItemMenu(context, item, special: special?.call(item) ?? const [])),
  ),
);

/// Everyone who worked on something, each opening what else they are in.
Section creditSection(
  BuildContext context, {
  required String id,
  required String title,
  required List<Credit> credits,
}) {
  final byId = {for (final credit in credits) credit.person.id: credit};
  return itemSection(
    context,
    id: id,
    title: title,
    items: [for (final credit in credits) credit.item],
    shape: CardShape.portrait,
    caption: (item) => (title: item.name ?? '', detail: describeCredit(byId[item.id]!)),
  );
}

String? describeCredit(Credit credit) {
  final all = [...credit.characters, ...credit.jobs.map(_describeJob).nonNulls];
  return all.isEmpty ? null : all.join(' / ');
}

String? _describeJob(PersonKind job) => switch (job) {
  PersonKind.director => t('job_director'),
  PersonKind.writer => t('job_writer'),
  PersonKind.producer => t('job_producer'),
  PersonKind.composer => t('job_composer'),
  PersonKind.creator => t('job_creator'),
  PersonKind.author => t('job_author'),
  PersonKind.editor => t('job_editor'),
  PersonKind.conductor => t('job_conductor'),
  PersonKind.lyricist => t('job_lyricist'),
  PersonKind.arranger => t('job_arranger'),
  PersonKind.engineer => t('job_engineer'),
  PersonKind.mixer || PersonKind.remixer => t('job_mixer'),
  PersonKind.illustrator || PersonKind.penciller || PersonKind.inker || PersonKind.coverArtist => t('job_illustrator'),
  PersonKind.colorist => t('job_colourist'),
  PersonKind.letterer => t('job_letterer'),
  PersonKind.translator => t('job_translator'),
  PersonKind.narrator => t('job_narrator'),
  _ => null,
};

/// Pictures from along the video, or just numbers where there are none. Select starts there.
Section chapterSection(BuildContext context, BaseItemDto item, {required ValueChanged<Duration> onSelect}) {
  final chapters = mapChapters(item);
  final hasPictures = chapters.any((chapter) => chapter.picture != null);
  final room = Room.of(context);
  final size = hasPictures ? room.wide : room.strip;
  final reached = chapters.indexAt(item.resumePosition);
  return Section(
    id: 'chapters',
    height: CardShelf.heightFor(context, size),
    builder: (node, {required isAutofocused}) => CardShelf(
      title: t('chapters'),
      count: chapters.length,
      size: size,
      focusNode: node,
      initialIndex: reached < 0 ? 0 : reached,
      onSelect: (index) => onSelect(chapters[index].start),
      builder: (context, index, {required isFocused}) => PictureCard(
        size: size,
        isFocused: isFocused,
        title: chapters[index].name,
        detail: formatClock(chapters[index].start),
        picture: hasPictures
            ? ArtworkImage(artwork: chapters[index].picture, width: size.width, icon: AppIcons.chapters, isCard: true)
            : ColoredBox(
                color: Palette.surfaceRaised,
                child: Center(child: Text('${index + 1}', style: TextStyles.heading)),
              ),
      ),
    ),
  );
}

String describeExtra(ExtraType? type) => switch (type) {
  ExtraType.behindTheScenes => t('extra_behind_the_scenes'),
  ExtraType.deletedScene => t('extra_deleted_scene'),
  ExtraType.interview => t('extra_interview'),
  ExtraType.scene => t('extra_scene'),
  ExtraType.sample => t('extra_sample'),
  ExtraType.featurette => t('extra_featurette'),
  ExtraType.short => t('extra_short'),
  ExtraType.trailer => t('trailer'),
  _ => t('extra_clip'),
};

/// The way to everything with the same genre, studio or tag. Null when there are none.
Section? exploreSection(BuildContext context, BaseItemDto item) {
  final kinds = switch (item.type) {
    BaseItemKind.musicVideo => const [BaseItemKind.musicVideo],
    BaseItemKind.book || BaseItemKind.audioBook => const [BaseItemKind.book, BaseItemKind.audioBook],
    _ => const [BaseItemKind.movie, BaseItemKind.series],
  };
  RowAction link(String label, IconData icon, ItemQuery query) => RowAction(
    label: label,
    icon: icon,
    onSelect: () => openList(context, title: label, query: query),
  );

  final links = [
    for (final genre in item.genreItems)
      if (genre.id case final String id)
        link(genre.name ?? '', AppIcons.genre, ItemQuery(kinds: kinds, genreIds: [id])),
    for (final studio in item.studios)
      if (studio.id case final String id)
        link(studio.name ?? '', AppIcons.studio, ItemQuery(kinds: kinds, studioIds: [id])),
    for (final tag in item.tags) link(tag, AppIcons.tag, ItemQuery(kinds: kinds, tags: [tag])),
  ];
  return links.isEmpty
      ? null
      : Section(
          id: 'explore',
          height: 110 * RoomText.growthOf(context),
          builder: (node, {required isAutofocused}) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              ListenableBuilder(
                listenable: node,
                builder: (_, _) => ShelfTitle(t('explore'), isActive: node.hasFocus),
              ),
              Padding(
                padding: Room.marginsOf(context),
                child: ButtonRow(focusNode: node, actions: links),
              ),
            ],
          ),
        );
}
