import 'dart:async';
import 'dart:math';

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
import '../requests/missing_around.dart';
import 'about_page.dart';
import 'details_heading.dart';
import 'details_page.dart';
import 'related_sections.dart';

/// A collection with what is in it, in the order its maker chose.
class CollectionScreen extends StatelessWidget {
  const CollectionScreen({super.key, required this.card});

  /// What is known about it already, which may be little more than its id.
  final BaseItemDto card;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        reloadOn: session.library.revision,
        load: () async {
          final [collection as BaseItemDto, contents as CollectionContents] = await Future.wait<Object>([
            session.library.getItem(card.id!),
            session.collections.getContents(card.id!),
          ]);
          return (collection: collection, contents: contents);
        },
        update: (loaded) => (collection: session.library.change.applyTo(loaded.collection), contents: loaded.contents),
        placeholder: DetailsPage.of(card, backdrop: card.backdrop),
        builder: (_, loaded) => MissingAround(
          item: loaded.collection,
          builder: (_, missing) =>
              _CollectionView(collection: loaded.collection, contents: loaded.contents, missing: missing),
        ),
      ),
    );
  }
}

class _CollectionView extends StatelessWidget {
  const _CollectionView({required this.collection, required this.contents, required this.missing});

  final BaseItemDto collection;
  final CollectionContents contents;

  /// What belongs to it that the library does not have.
  final List<BaseItemDto> missing;

  /// The grid itself says why when a long one does not come.
  bool get _isEmpty => switch (contents.list) {
    final PagedList<BaseItemDto> list => list.total == 0,
    null => contents.groups.isEmpty,
  };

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
        favoriteButton(context, collection),
        ?moreAction(context, collection),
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
        if (missing.isNotEmpty) missingSection(context, missing),
      ],
    );
  }

  BaseItemDto? get _firstItem => contents.groups.firstOrNull?.items.firstOrNull ?? contents.list?[0];

  /// No higher than its cards, so that what comes after it is in sight.
  double _gridHeight(BuildContext context, PagedList<BaseItemDto> list) => switch (list.total) {
    null => DetailsPage.heightLeft(context),
    final total => min(
      DetailsPage.heightLeft(context),
      ItemGrid.heightFor(context, count: total, shape: _shapeOf(list[0]?.type)),
    ),
  };

  Section _grid(BuildContext context, PagedList<BaseItemDto> list) => Section(
    id: 'all',
    height: _gridHeight(context, list),
    builder: (node, {required isAutofocused}) => Observe(
      list.revision,
      builder: (context, _) => ItemGrid(
        items: list,
        focusNode: node,
        shape: _shapeOf(list[0]?.type),
        onSelect: (item) => openItem(context, item),
        onPlay: (item) => playWithKey(context, item),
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
