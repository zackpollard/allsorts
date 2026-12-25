import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/item_card.dart';
import '../components/load_view.dart';
import '../components/room.dart';
import '../components/tabbed_view.dart';
import '../i18n.dart';
import '../scope.dart';
import 'item_list_view.dart';
import 'search_view.dart';
import 'shelves_page.dart';

/// A library with a tab for each way to look at it, opening on the one its viewer chose.
class LibraryView extends StatelessWidget {
  const LibraryView({super.key, required this.view, required this.focusNode});

  final BaseItemDto view;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final sections = LibrarySection.of(view);
    if (sections.length == 1) {
      return _SectionView(view: view, section: sections.single, focusNode: focusNode, top: Room.of(context).topBar);
    }

    // The tab to start on, and how each list was left, come with the profile.
    final profile = SessionScope.of(context).profile;
    return LoadView(
      load: profile.load,
      isPulled: false,
      focusNode: focusNode,
      builder: (context, _) => TabbedView(
        focusNode: focusNode,
        initialId: profile.custom(LibrarySection.startSettingFor(view)).value,
        tabs: [
          for (final section in sections)
            ViewTab(
              id: section.stored,
              label: describeSection(section, view),
              hasTools: section.queryFor(view) != null,
              builder: (node) => _SectionView(view: view, section: section, focusNode: node),
            ),
        ],
      ),
    );
  }
}

String describeSection(LibrarySection section, BaseItemDto view) => switch (section) {
  LibrarySection.films => t('films'),
  LibrarySection.series => t('series'),
  LibrarySection.musicVideos => t('music_videos'),
  LibrarySection.folders => t('folders'),
  LibrarySection.suggestions => t('suggestions'),
  LibrarySection.upcoming => t('upcoming'),
  LibrarySection.mixed => t('films_and_series'),
  LibrarySection.favorites => t('favorites'),
  LibrarySection.episodes => t('episodes'),
  LibrarySection.collections => t('collections'),
  LibrarySection.genres => t('genres'),
  LibrarySection.studios when view.collectionType == CollectionType.tvshows => t('networks'),
  LibrarySection.studios => t('studios'),
  LibrarySection.playlists => t('playlists'),
  LibrarySection.books => t('books'),
  LibrarySection.authors => t('authors'),
};

class _SectionView extends StatelessWidget {
  const _SectionView({required this.view, required this.section, required this.focusNode, this.top = 0});

  final BaseItemDto view;
  final LibrarySection section;
  final FocusNode focusNode;
  final double top;

  @override
  Widget build(BuildContext context) {
    if (section.queryFor(view) case final ItemQuery query) {
      return ItemListView(
        query: query,
        shape: _shape,
        focusNode: focusNode,
        top: top,
        settingsName: section.settingsNameFor(view),
        onSearch: () => openSearch(context, library: view),
      );
    }

    final browse = SessionScope.of(context).library.browse;
    return switch (section) {
      LibrarySection.genres => ShelvesPage(focusNode: focusNode, load: () => browse.getGenres(view), isLazy: true),
      LibrarySection.upcoming => ShelvesPage(
        focusNode: focusNode,
        load: () => browse.getUpcoming(view),
        emptyMessage: t('upcoming_empty'),
      ),
      _ => ShelvesPage(
        focusNode: focusNode,
        load: () => browse.getSuggestions(view),
        emptyMessage: t('suggestions_empty'),
      ),
    };
  }

  CardShape get _shape => switch (section) {
    LibrarySection.episodes || LibrarySection.musicVideos || LibrarySection.studios => CardShape.wide,
    LibrarySection.folders ||
    LibrarySection.favorites when view.collectionType == CollectionType.musicvideos => CardShape.wide,
    // The server makes square pictures for them.
    LibrarySection.playlists => CardShape.square,
    LibrarySection.favorites when view.collectionType == CollectionType.playlists => CardShape.square,
    LibrarySection.authors => CardShape.portrait,
    _ => CardShape.poster,
  };
}
