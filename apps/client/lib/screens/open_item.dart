import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/item_card.dart';
import '../scope.dart';
import '../theme.dart';
import 'details/collection_screen.dart';
import 'details/person_screen.dart';
import 'details/playlist_screen.dart';
import 'details/season_screen.dart';
import 'details_screen.dart';
import 'item_list_view.dart';
import 'live_tv/channel_screen.dart';
import 'live_tv/live_tv_actions.dart';
import 'live_tv/live_tv_view.dart';
import 'live_tv/programme_screen.dart';
import 'music/album_screen.dart';
import 'music/artist_screen.dart';
import 'music/music_list_view.dart';
import 'music/music_view.dart';
import 'photos/photo_list.dart';
import 'photos/photo_viewer.dart';
import 'photos/photos_view.dart';
import 'library_view.dart';
import 'requests/outside_list.dart';
import 'requests/outside_screen.dart';

/// Opens an item the way its kind asks for. A song on its own is where a mix starts. With [isReplacing], Back
/// passes over the screen it was opened from.
void openItem(BuildContext context, BaseItemDto item, {bool isReplacing = false}) {
  if (openBroadcast(context, item)) {
    return;
  }

  if (item.isSong) {
    unawaited(SessionScope.of(context).music.playMix(item));
    return;
  }

  final navigator = Navigator.of(context);
  final route = pageOf(context, item);
  unawaited(isReplacing ? navigator.pushReplacement(route) : navigator.push(route));
}

/// The page about an item, for someone who only wants to look at it. Never plays anything.
Route<void> pageOf(BuildContext context, BaseItemDto item) =>
    screenRoute(_screenFor(context, item), hasCorner: item.type != BaseItemKind.photo);

/// Opens any list as a page of its own, such as everything with one tag.
void openList(
  BuildContext context, {
  required String title,
  required ItemQuery query,
  CardShape shape = CardShape.poster,
}) => unawaited(Navigator.of(context).push(screenRoute<void>(_ListScreen(title: title, query: query, shape: shape))));

Widget _screenFor(BuildContext context, BaseItemDto item) => switch (item.type) {
  BaseItemKind.genre || BaseItemKind.studio when item.isOutside => OutsideListScreen.about(context, item),
  _ when item.isOutside => OutsideScreen(item: item),
  _ when item.isTvChannel => ChannelScreen(channelId: item.id!),
  _ when item.isProgramme => ProgrammeScreen(programmeId: item.id!),
  BaseItemKind.boxSet => CollectionScreen(collectionId: item.id!),
  BaseItemKind.playlist => PlaylistScreen(playlistId: item.id!),
  BaseItemKind.season => SeasonScreen(seasonId: item.id!),
  BaseItemKind.person => PersonScreen(personId: item.id!),
  BaseItemKind.genre || BaseItemKind.studio => _ListScreen(title: item.name ?? '', query: ItemQuery.about(item)),
  BaseItemKind.collectionFolder || BaseItemKind.userView => _LibraryScreen(view: item),
  _ when item.isContainer => _ListScreen(title: item.name ?? '', query: ItemQuery.inside(item)),
  BaseItemKind.photoAlbum => PhotoFolderScreen(folder: item),
  BaseItemKind.photo => PhotoViewer(first: item, load: () => SessionScope.of(context).photos.reelAround(item)),
  BaseItemKind.musicAlbum => AlbumScreen(albumId: item.id!),
  BaseItemKind.audio when item.albumId != null => AlbumScreen(albumId: item.albumId!),
  BaseItemKind.musicArtist => ArtistScreen(artistId: item.id!),
  BaseItemKind.musicGenre => MusicListScreen(
    query: MusicQuery(MusicKind.albums, genreId: item.id),
    title: item.name ?? '',
    whole: item,
  ),
  _ => DetailsScreen(itemId: item.id!),
};

/// What a library shows under its tab.
Widget tabFor(BaseItemDto view, FocusNode focusNode) => switch (view.collectionType) {
  CollectionType.livetv => LiveTvView(focusNode: focusNode),
  CollectionType.homevideos => PhotosView(view: view, focusNode: focusNode),
  CollectionType.music => MusicView(view: view, focusNode: focusNode),
  _ => LibraryView(view: view, focusNode: focusNode),
};

/// The tabs of a library, by what a setting remembers them by. It opens on the first unless someone chose another.
Map<String, String> describeTabs(BaseItemDto view) => switch (view.collectionType) {
  CollectionType.livetv => {for (final tab in LiveTvTab.values) tab.id: tab.label},
  CollectionType.homevideos => describePhotoTabs(),
  CollectionType.music => describeMusicTabs(),
  _ => {for (final section in LibrarySection.of(view)) section.stored: describeSection(section, view)},
};

/// A library as a page of its own, with its name where the navigation otherwise is.
class _LibraryScreen extends StatefulWidget {
  const _LibraryScreen({required this.view});

  final BaseItemDto view;

  @override
  State<_LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<_LibraryScreen> {
  /// Focus waits here until what is in the library has loaded.
  final _content = FocusNode()..requestFocus();

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Stack(
      children: [
        Positioned.fill(child: tabFor(widget.view, _content)),
        PositionedDirectional(
          start: Sizes.gutter,
          end: Sizes.gutter,
          top: 32,
          child: Text(widget.view.name ?? '', style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}

class _ListScreen extends StatelessWidget {
  const _ListScreen({required this.title, required this.query, this.shape = CardShape.poster});

  final String title;
  final ItemQuery query;
  final CardShape shape;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: ItemListView(query: query, title: title, shape: shape, top: Sizes.titleTop),
  );
}
