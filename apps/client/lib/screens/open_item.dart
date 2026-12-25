import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/item_card.dart';
import '../components/room.dart';
import '../components/tabbed_view.dart';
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
import 'libraries_view.dart';
import 'library_view.dart';
import 'requests/outside_list.dart';
import 'requests/outside_screen.dart';
import 'under_title.dart';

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

  if (item.type case BaseItemKind.collectionFolder || BaseItemKind.userView) {
    SessionScope.of(context).home.lastLibrary.value = item;
  }
  final navigator = Navigator.of(context);
  final route = pageOf(context, item);
  unawaited(isReplacing ? navigator.pushReplacement(route) : navigator.push(route));
}

/// The page about an item, for someone who only wants to look at it. Never plays anything.
Route<void> pageOf(BuildContext context, BaseItemDto item) => switch (_screenFor(context, item)) {
  final PhotoViewer viewer => photoRoute(viewer),
  final screen => screenRoute(screen),
};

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
  BaseItemKind.boxSet => CollectionScreen(card: item),
  BaseItemKind.playlist => PlaylistScreen(playlistId: item.id!),
  BaseItemKind.season => SeasonScreen(card: item),
  BaseItemKind.person => PersonScreen(card: item),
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
  _ => DetailsScreen(card: item),
};

/// What a library shows under its tab.
Widget tabFor(BaseItemDto view, FocusNode focusNode) => switch (view.collectionType) {
  CollectionType.livetv => LiveTvView(focusNode: focusNode),
  CollectionType.homevideos => PhotosView(view: view, focusNode: focusNode),
  CollectionType.music => MusicView(view: view, focusNode: focusNode),
  _ => LibraryView(view: view, focusNode: focusNode),
};

/// The tabs of a library, by what a setting remembers them by. It opens on the first unless someone chose another.
Map<String, String> describeTabs(BaseItemDto view, Room room) => switch (view.collectionType) {
  CollectionType.livetv => {for (final tab in liveTvTabsIn(room)) tab.id: tab.label},
  CollectionType.homevideos => describePhotoTabs(),
  CollectionType.music => describeMusicTabs(),
  _ => {for (final section in LibrarySection.of(view)) section.stored: describeSection(section, view)},
};

/// One of the places of the first screen as a page of its own, with its name where the navigation otherwise is.
class PlaceScreen extends StatefulWidget {
  const PlaceScreen({super.key, required this.title, this.onTitle, required this.builder});

  final String title;

  /// See [UnderTitle.onSelect].
  final VoidCallback? onTitle;

  /// What it shows. Its first stop for the remote takes [node].
  final Widget Function(FocusNode node) builder;

  @override
  State<PlaceScreen> createState() => _PlaceScreenState();
}

class _PlaceScreenState extends State<PlaceScreen> {
  /// Focus waits here until what is there has loaded.
  final _content = PageNode()..requestFocus();

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: UnderTitle(widget.title, onSelect: widget.onTitle, node: _content, child: widget.builder(_content)),
  );
}

/// A library as a page of its own. Its title leads straight to the others.
class _LibraryScreen extends StatefulWidget {
  const _LibraryScreen({required this.view});

  final BaseItemDto view;

  @override
  State<_LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<_LibraryScreen> {
  late final List<BaseItemDto> _views = SessionScope.of(context).home.keptViews ?? const [];
  late BaseItemDto _view = widget.view;

  bool get _isOneOfMany => _views.any((view) => view.id != _view.id);

  Future<void> _change() async {
    final next = await chooseLibrary(context, _views, open: _view.id);
    if (next != null && mounted) {
      setState(() => _view = _views.firstWhere((view) => view.id == next));
      SessionScope.of(context).home.lastLibrary.value = _view;
    }
  }

  @override
  Widget build(BuildContext context) => PlaceScreen(
    key: ValueKey(_view.id),
    title: _view.name ?? '',
    onTitle: _isOneOfMany ? () => unawaited(_change()) : null,
    builder: (node) => tabFor(_view, node),
  );
}

class _ListScreen extends StatefulWidget {
  const _ListScreen({required this.title, required this.query, this.shape = CardShape.poster});

  final String title;
  final ItemQuery query;
  final CardShape shape;

  @override
  State<_ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<_ListScreen> {
  final _content = PageNode();

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  /// On a small page its name stands beside the arrow, as that of a library does.
  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    return ColoredBox(
      color: Palette.background,
      child: UnderTitle(
        room.isTight ? widget.title : null,
        node: _content,
        child: ItemListView(
          query: widget.query,
          title: room.isTight ? null : widget.title,
          shape: widget.shape,
          focusNode: _content,
          top: room.isTight ? room.topBar : room.titleTop,
        ),
      ),
    );
  }
}
