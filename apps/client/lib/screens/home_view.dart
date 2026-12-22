import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/backdrop.dart';
import '../components/item_card.dart';
import '../components/item_heading.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/section_column.dart';
import '../components/shelf_row.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';
import 'item_menu.dart';
import 'open_item.dart';

/// Shelves of things to watch, with the highlighted one described above them.
class HomeView extends StatefulWidget {
  const HomeView({super.key, required this.views, required this.focusNode});

  final List<BaseItemDto> views;
  final FocusNode focusNode;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  static const _shelvesTop = 340.0;

  late final Library _library = SessionScope.of(context).library;
  final _highlighted = ValueNotifier<BaseItemDto?>(null);

  @override
  void dispose() {
    _highlighted.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LoadView(
    focusNode: widget.focusNode,
    reloadOn: _library.revision,
    load: () => _library.getHome(widget.views),
    builder: (context, shelves) => shelves.isEmpty
        ? Center(child: Text(t('library_empty'), style: TextStyles.heading))
        : Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder(
                  valueListenable: _highlighted,
                  builder: (context, item, _) => _Highlight(item: item ?? shelves.first.items.first),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: _shelvesTop,
                bottom: 0,
                child: Observe(
                  SessionScope.of(context).profile.showsEpisodePictures,
                  builder: (context, showsEpisodes) =>
                      _shelves(shelves, showsEpisodes ? null : (item) => item.seriesWide),
                ),
              ),
            ],
          ),
  );

  Widget _shelves(List<Shelf> shelves, ArtworkPicker? artwork) => SectionColumn(
    firstNode: widget.focusNode,
    sections: [
      for (final shelf in shelves)
        Section(
          id: '${shelf.kind.name} ${shelf.view?.id}',
          height: ShelfRow.heightFor(_shape(shelf)),
          builder: (node, {required isAutofocused}) => ShelfRow(
            title: _title(shelf),
            items: shelf.items,
            shape: _shape(shelf),
            artwork: _shape(shelf) == CardShape.wide ? artwork : null,
            focusNode: node,
            isAutofocused: isAutofocused,
            onHighlight: (item) => _highlighted.value = item,
            onSelect: (item) => openItem(context, item),
            onHold: (item) => unawaited(showItemMenu(context, item)),
          ),
        ),
    ],
  );

  CardShape _shape(Shelf shelf) => shelf.kind == ShelfKind.latest ? CardShape.poster : CardShape.wide;

  String _title(Shelf shelf) => switch (shelf.kind) {
    ShelfKind.continueWatching => t('continue_watching'),
    ShelfKind.nextUp => t('next_up'),
    ShelfKind.latest => t('latest_in', {'library': shelf.view?.name ?? ''}),
  };
}

class _Highlight extends StatelessWidget {
  const _Highlight({required this.item});

  final BaseItemDto item;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: Backdrop(artwork: item.backdrop ?? item.wide)),
      PositionedDirectional(
        start: Sizes.gutter,
        top: 116,
        width: 660,
        child: ItemHeading(item: item),
      ),
    ],
  );
}
