import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/quiet_panel.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';

/// What someone might want to hear: new music, what they play most, and their favourites.
class SuggestionsView extends StatelessWidget {
  const SuggestionsView({super.key, required this.viewId, required this.focusNode});

  final String viewId;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return LoadView(
      focusNode: focusNode,
      reloadOn: session.library.revision,
      load: () => session.musicLibrary.getSuggestions(viewId),
      builder: (context, shelves) => shelves.isEmpty
          ? QuietPanel(message: t('library_empty'), focusNode: focusNode)
          : SectionColumn(
              firstNode: focusNode,
              sections: [
                for (final shelf in shelves)
                  Section(
                    id: shelf.kind,
                    height: ShelfRow.heightFor(context, _shape(shelf)),
                    builder: (node, {required isAutofocused}) => ShelfRow(
                      title: _title(shelf),
                      items: shelf.items,
                      shape: _shape(shelf),
                      focusNode: node,
                      isAutofocused: isAutofocused,
                      onSelect: (item) => openItem(context, item),
                      onHold: (item) => unawaited(showItemMenu(context, item)),
                      onPlay: (item) => playWithKey(context, item),
                    ),
                  ),
              ],
            ),
    );
  }

  CardShape _shape(MusicShelf shelf) =>
      shelf.kind == MusicShelfKind.favoriteArtists ? CardShape.round : CardShape.square;

  String _title(MusicShelf shelf) => switch (shelf.kind) {
    MusicShelfKind.latest => t('sort_added'),
    MusicShelfKind.recent => t('sort_heard'),
    MusicShelfKind.frequent => t('sort_most_heard'),
    MusicShelfKind.favoriteArtists => t('favorite_artists'),
    MusicShelfKind.favoriteAlbums => t('favorite_albums'),
    MusicShelfKind.favoriteSongs => t('favorite_songs'),
  };
}
