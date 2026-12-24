import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/artwork_image.dart';
import '../../components/backdrop.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/room.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../components/theme_media.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../details/related_sections.dart';
import '../item_menu.dart';
import '../play_item.dart';
import 'music_list_view.dart';
import 'song_list.dart';

/// An artist, with their songs, albums and music like theirs.
class ArtistScreen extends StatelessWidget {
  const ArtistScreen({super.key, required this.artistId});

  final String artistId;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        load: () => session.musicLibrary.getArtist(artistId),
        reloadOn: session.library.revision,
        builder: (context, page) => _ArtistView(page: page),
      ),
    );
  }
}

class _ArtistView extends StatefulWidget {
  const _ArtistView({required this.page});

  final ArtistPage page;

  @override
  State<_ArtistView> createState() => _ArtistViewState();
}

class _ArtistViewState extends State<_ArtistView> {
  static const _photoSize = 190.0;
  static const _headingHeight = 400.0;
  static const _shownSongs = 5;

  late final MusicPlayer _music = SessionScope.of(context).music;
  late PagedList<BaseItemDto> _songs = PagedList.of([...widget.page.songs.take(_shownSongs)]);

  BaseItemDto get _artist => widget.page.artist;

  @override
  void didUpdateWidget(_ArtistView old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page) {
      _songs = PagedList.of([...widget.page.songs.take(_shownSongs)]);
    }
  }

  void _openSongs() => unawaited(
    Navigator.of(context).push(
      screenRoute<void>(
        MusicListScreen(
          query: MusicQuery(MusicKind.songs, artistId: _artist.id),
          title: _artist.name ?? '',
          whole: _artist,
        ),
      ),
    ),
  );

  List<RowAction> _actions() => [
    if (widget.page.songs.isNotEmpty && canPlayItem(context, _artist)) ...[
      RowAction(label: t('play'), icon: AppIcons.play, onSelect: () => unawaited(_music.play(_artist))),
      RowAction(
        label: t('shuffle'),
        icon: AppIcons.shuffle,
        onSelect: () => unawaited(_music.play(_artist, isShuffled: true)),
      ),
      RowAction(label: t('instant_mix'), icon: AppIcons.mix, onSelect: () => unawaited(_music.playMix(_artist))),
    ],
    if (widget.page.songs.isNotEmpty) RowAction(label: t('all_songs'), icon: AppIcons.queue, onSelect: _openSongs),
    favoriteButton(context, _artist, isIconOnly: true),
    ?moreAction(context, _artist, special: queueActions(context, _artist), isIconOnly: true),
  ];

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    return Stack(
      children: [
        Positioned.fill(child: Backdrop(artwork: _artist.backdrop)),
        Positioned.fill(child: ThemeMedia(item: _artist)),
        Positioned.fill(
          child: SectionColumn(
            peek: 60,
            sections: [
              Section(id: 'heading', height: _headingHeight, builder: _buildHeading),
              if (page.songs.isNotEmpty)
                Section(
                  id: 'songs',
                  height: ShelfTitle.heightOf(context) + _songs.total! * SongList.rowHeightOf(context) + 20,
                  builder: _buildSongs,
                ),
              if (page.albums.isNotEmpty)
                itemSection(
                  context,
                  id: 'albums',
                  title: t('albums'),
                  items: page.albums,
                  shape: CardShape.square,
                  caption: _captionWithYear,
                ),
              if (page.appearsOn.isNotEmpty)
                itemSection(
                  context,
                  id: 'appears_on',
                  title: t('appears_on'),
                  items: page.appearsOn,
                  shape: CardShape.square,
                ),
              if (page.videos.isNotEmpty)
                itemSection(context, id: 'videos', title: t('music_videos'), items: page.videos, shape: CardShape.wide),
              if (page.similar.isNotEmpty)
                itemSection(
                  context,
                  id: 'similar',
                  title: t('more_like_this'),
                  items: page.similar,
                  shape: CardShape.round,
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// All of these are by the same artist, so the year says more.
  Caption _captionWithYear(BaseItemDto album) => (title: album.name ?? '', detail: album.productionYear?.toString());

  Widget _buildHeading(FocusNode node, {required bool isAutofocused}) {
    final overview = _artist.overview ?? '';
    return Padding(
      padding: Room.marginsOf(context).copyWith(top: 90),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 26,
        children: [
          SizedBox(
            height: _photoSize,
            child: Row(
              spacing: 32,
              children: [
                ClipOval(
                  child: SizedBox.square(
                    dimension: _photoSize,
                    child: ArtworkImage(artwork: _artist.poster, width: _photoSize, icon: AppIcons.person),
                  ),
                ),
                Flexible(
                  child: SizedBox(
                    width: 640,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _artist.name ?? '',
                          style: TextStyles.display,
                          maxLines: overview.isEmpty ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (_artist.genres.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(_artist.genres.take(3).join(', '), style: TextStyles.small),
                        ],
                        if (overview.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(overview, style: TextStyles.body, maxLines: 3, overflow: TextOverflow.ellipsis),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          ButtonRow(focusNode: node, isAutofocused: isAutofocused, actions: _actions()),
        ],
      ),
    );
  }

  Widget _buildSongs(FocusNode node, {required bool isAutofocused}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ListenableBuilder(
        listenable: node,
        builder: (context, _) => ShelfTitle(t('songs'), isActive: node.hasFocus),
      ),
      Expanded(
        child: SongList(
          songs: _songs,
          focusNode: node,
          isAutofocused: isAutofocused,
          hasAlbums: true,
          hasArtists: false,
          padding: Room.marginsOf(context, inset: SongRow.inset),
          onSelect: (index) => unawaited(_music.playAll(widget.page.songs, start: index)),
          onHold: (index) => unawaited(showItemMenu(context, widget.page.songs[index], pageId: _artist.id)),
        ),
      ),
    ],
  );
}
