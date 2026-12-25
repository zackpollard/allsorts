import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/tabbed_view.dart';
import '../../i18n.dart';
import '../../scope.dart';
import 'music_list_view.dart';
import 'suggestions_view.dart';

/// The tabs of such a library, by what a setting remembers them by.
Map<String, String> describeMusicTabs() => {
  'suggestions': t('suggestions'),
  'albums': t('albums'),
  'albumartists': t('album_artists'),
  'artists': t('artists'),
  'playlists': t('playlists'),
  'songs': t('songs'),
  'genres': t('genres'),
};

/// A music library.
class MusicView extends StatelessWidget {
  const MusicView({super.key, required this.view, required this.focusNode});

  final BaseItemDto view;
  final FocusNode focusNode;

  /// What the lists show. Suggestions are rows of their own.
  static const _kinds = {
    'albums': MusicKind.albums,
    'albumartists': MusicKind.albumArtists,
    'artists': MusicKind.artists,
    'playlists': MusicKind.playlists,
    'songs': MusicKind.songs,
    'genres': MusicKind.genres,
  };

  @override
  Widget build(BuildContext context) {
    // The tab to start on is shared with the official apps, and comes with the profile.
    final profile = SessionScope.of(context).profile;
    return LoadView(
      load: profile.load,
      isPulled: false,
      focusNode: focusNode,
      builder: (context, _) => TabbedView(
        focusNode: focusNode,
        initialId: profile.custom(LibrarySection.startSettingFor(view)).value,
        tabs: [
          for (final MapEntry(key: id, value: label) in describeMusicTabs().entries)
            ViewTab(id: id, label: label, hasTools: _hasTools(_kinds[id]), builder: (node) => _tab(_kinds[id], node)),
        ],
      ),
    );
  }

  static bool _hasTools(MusicKind? kind) => kind != null && (kind.sorts.isNotEmpty || kind.filterGroups.isNotEmpty);

  Widget _tab(MusicKind? kind, FocusNode node) => kind == null
      ? SuggestionsView(viewId: view.id!, focusNode: node)
      : MusicListView(
          // Playlists are kept outside the libraries.
          query: MusicQuery(kind, parentId: kind == MusicKind.playlists ? null : view.id),
          focusNode: node,
        );
}
