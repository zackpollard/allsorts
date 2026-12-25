import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/card_row.dart';
import '../../components/item_card.dart';
import '../../components/item_grid.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/picture_card.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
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
          isOnlyRow: loaded.contents.isEmpty,
          builder: (_, missing) =>
              _CollectionView(collection: loaded.collection, contents: loaded.contents, missing: missing),
        ),
      ),
    );
  }
}

class _CollectionView extends StatelessWidget {
  const _CollectionView({required this.collection, required this.contents, required this.missing});

  static const _rowGap = 16.0;
  static const _failureHeight = 230.0;

  final BaseItemDto collection;
  final CollectionContents contents;

  /// What belongs to it that the library does not have.
  final List<BaseItemDto> missing;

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

  /// A grid that scrolls by itself would fill a page with less room, and under a finger nobody finds a way past it.
  static bool _hasGrid(BuildContext context) => Room.of(context).isAmple && !Hands.canTouch(context);

  @override
  Widget build(BuildContext context) {
    final list = contents.list;
    return list == null || _hasGrid(context)
        ? _buildPage(context)
        : Observe(list.revision, builder: (context, _) => _buildPage(context));
  }

  Widget _buildPage(BuildContext context) {
    final session = SessionScope.of(context);
    return DetailsPage(
      backdrop: collection.backdrop ?? _firstItem?.backdrop,
      theme: collection,
      heading: (node) => DetailsHeading(item: collection, focusNode: node),
      canOpenHeading: hasAbout(collection),
      onPlay: () => playWithKey(context, collection),
      actions: pageActions(context, collection, [
        if (!contents.isEmpty && canPlayItem(context, collection)) ...[
          PageAction(
            RowAction(
              label: t('play'),
              icon: AppIcons.play,
              isMain: true,
              onSelect: () => unawaited(playItem(context, collection)),
            ),
          ),
          PageAction(
            RowAction(
              label: t('shuffle'),
              icon: AppIcons.shuffle,
              onSelect: () => unawaited(shuffleItem(context, collection)),
            ),
          ),
        ],
        if (!contents.isEmpty)
          PageAction(playedButton(context, collection), entry: playedAction(context, collection), isLater: true),
        PageAction(favoriteButton(context, collection), entry: favoriteAction(context, collection)),
      ]),
      sections: [
        if (contents.isEmpty)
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
        if (contents.list case final PagedList<BaseItemDto> list)
          if (_hasGrid(context)) _grid(context, list) else ..._gridRows(context, list),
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
        onHold: (item) => _onHold(context, item),
      ),
    ),
  );

  void _onHold(BuildContext context, BaseItemDto item) =>
      unawaited(showItemMenu(context, item, special: _special(context, item)));

  /// The same cards as part of the page.
  List<Section> _gridRows(BuildContext context, PagedList<BaseItemDto> list) {
    final shape = _shapeOf(list[0]?.type);
    final (:columns, :card) = shape.gridOn(context);
    return [
      if (list case PagedList(total: null, :final Exception failure))
        Section(
          id: 'all-failure',
          height: _failureHeight * RoomText.growthOf(context),
          builder: (node, {required isAutofocused}) =>
              ErrorPanel.of(failure, focusNode: node, onRetry: () => unawaited(list.retry(0))),
        ),
      for (var first = 0; first < (list.total ?? 0); first += columns)
        Section(
          id: 'all-$first',
          height: card.height + PictureCard.labelHeightOf(context) + _rowGap,
          isRow: true,
          builder: (node, {required isAutofocused}) => _GridRow(
            list: list,
            first: first,
            count: min(columns, list.total! - first),
            shape: shape,
            focusNode: node,
            onHold: (item) => _onHold(context, item),
          ),
        ),
    ];
  }
}

/// Some of the cards beside each other. What did not come is asked for again each time that they come into sight, and
/// when someone presses its place.
class _GridRow extends StatefulWidget {
  const _GridRow({
    required this.list,
    required this.first,
    required this.count,
    required this.shape,
    required this.focusNode,
    required this.onHold,
  });

  final PagedList<BaseItemDto> list;
  final int first;
  final int count;
  final CardShape shape;
  final FocusNode focusNode;
  final ValueChanged<BaseItemDto> onHold;

  @override
  State<_GridRow> createState() => _GridRowState();
}

class _GridRowState extends State<_GridRow> {
  BaseItemDto? _at(int index) => widget.list[widget.first + index];

  @override
  void initState() {
    super.initState();
    for (final index in {0, widget.count - 1}) {
      unawaited(widget.list.retry(widget.first + index));
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.shape.gridOn(context).card;
    return CardRow(
      count: widget.count,
      extent: size.width + Room.of(context).cardGap,
      height: size.height + PictureCard.labelHeightOf(context),
      focusNode: widget.focusNode,
      idOf: (index) => _at(index)?.id,
      onSelect: (index) => switch (_at(index)) {
        final BaseItemDto item => openItem(context, item),
        null => unawaited(widget.list.retry(widget.first + index)),
      },
      onHold: (index) => switch (_at(index)) {
        final BaseItemDto item => widget.onHold(item),
        null => null,
      },
      onPlay: (index) => switch (_at(index)) {
        final BaseItemDto item => playWithKey(context, item),
        null => false,
      },
      builder: (context, index, {required isFocused}) {
        unawaited(widget.list.ensure(widget.first + index));
        final item = _at(index);
        return item == null
            ? EmptyCard(shape: widget.shape, size: size, isFocused: isFocused)
            : ItemCard(item: item, shape: widget.shape, size: size, isFocused: isFocused);
      },
    );
  }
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
