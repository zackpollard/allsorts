import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/item_grid.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../attempt.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import 'about_page.dart';
import 'details_heading.dart';
import 'details_page.dart';
import 'related_sections.dart';

/// A collection with what is in it, in the order its maker chose.
class CollectionScreen extends StatelessWidget {
  const CollectionScreen({super.key, required this.collectionId});

  final String collectionId;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        reloadOn: session.library.revision,
        load: () async {
          final [collection as BaseItemDto, contents as CollectionContents] = await Future.wait<Object>([
            session.library.getItem(collectionId),
            session.collections.getContents(collectionId),
          ]);
          return _CollectionView(collection: collection, contents: contents);
        },
        builder: (context, view) => view,
      ),
    );
  }
}

class _CollectionView extends StatelessWidget {
  const _CollectionView({required this.collection, required this.contents});

  final BaseItemDto collection;
  final CollectionContents contents;

  bool get _isEmpty => contents.groups.isEmpty && (contents.list?.total ?? 0) == 0;

  List<ItemAction> _special(BuildContext context, BaseItemDto item) {
    final session = SessionScope.of(context);
    return [
      if (session.profile.canManageCollections)
        ItemAction(
          label: t('remove_from_collection'),
          icon: AppIcons.close,
          onSelect: () => attempt(context, () => session.collections.remove(collection.id!, [item.id!])),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final library = session.library;
    return DetailsPage(
      backdrop: collection.backdrop ?? _firstItem?.backdrop,
      theme: collection,
      heading: (node) => DetailsHeading(item: collection, focusNode: node),
      canOpenHeading: hasAbout(collection),
      onPlay: () => playWithKey(context, collection),
      actions: [
        if (!_isEmpty && canPlayItem(context, collection)) ...[
          RowAction(label: t('play'), icon: AppIcons.play, onSelect: () => unawaited(playItem(context, collection))),
          RowAction(
            label: t('shuffle'),
            icon: AppIcons.shuffle,
            onSelect: () => unawaited(shuffleItem(context, collection)),
          ),
        ],
        if (!_isEmpty)
          RowAction(
            label: t('watched'),
            icon: collection.isPlayed ? AppIcons.watched : AppIcons.check,
            isOn: collection.isPlayed,
            onSelect: () =>
                unawaited(attempt(context, () => library.setPlayed(collection.id!, isPlayed: !collection.isPlayed))),
          ),
        RowAction(
          label: t('favorite'),
          icon: collection.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
          isOn: collection.isFavorite,
          onSelect: () => unawaited(
            attempt(context, () => library.setFavorite(collection.id!, isFavorite: !collection.isFavorite)),
          ),
        ),
        RowAction(
          label: t('more'),
          icon: AppIcons.more,
          onSelect: () => unawaited(showItemMenu(context, collection, pageId: collection.id)),
        ),
      ],
      sections: [
        if (_isEmpty)
          Section(
            id: 'empty',
            height: 200,
            canFocus: false,
            builder: (_, {required isAutofocused}) => ShelfTitle(
              t(session.profile.canManageCollections ? 'collection_empty' : 'nothing_in_it'),
              isActive: false,
            ),
          ),
        for (final group in contents.groups)
          itemSection(
            context,
            id: group.kind?.value ?? 'other',
            title: _describeKind(group.kind),
            items: group.items,
            shape: _shapeOf(group.kind),
            special: (item) => _special(context, item),
          ),
        if (contents.list case final PagedList<BaseItemDto> list) _grid(context, list),
      ],
    );
  }

  BaseItemDto? get _firstItem => contents.groups.firstOrNull?.items.firstOrNull ?? contents.list?[0];

  Section _grid(BuildContext context, PagedList<BaseItemDto> list) => Section(
    id: 'all',
    height: DetailsPage.heightLeft(context),
    builder: (node, {required isAutofocused}) => Observe(
      list.revision,
      builder: (context, _) => ItemGrid(
        items: list,
        focusNode: node,
        shape: _shapeOf(list[0]?.type),
        onSelect: (item) => openItem(context, item),
        onHold: (item) => unawaited(showItemMenu(context, item, special: _special(context, item))),
      ),
    ),
  );
}

CardShape _shapeOf(BaseItemKind? kind) => switch (kind) {
  BaseItemKind.episode || BaseItemKind.video || BaseItemKind.musicVideo => CardShape.wide,
  BaseItemKind.musicAlbum => CardShape.square,
  _ => CardShape.poster,
};

String _describeKind(BaseItemKind? kind) => switch (kind) {
  BaseItemKind.movie => t('films'),
  BaseItemKind.series => t('series'),
  BaseItemKind.season => t('seasons'),
  BaseItemKind.episode => t('episodes'),
  BaseItemKind.video => t('videos'),
  BaseItemKind.musicVideo => t('music_videos'),
  BaseItemKind.musicAlbum => t('albums'),
  BaseItemKind.book => t('books'),
  BaseItemKind.audioBook => t('audiobooks'),
  BaseItemKind.boxSet => t('collections'),
  _ => t('other'),
};
