import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/artwork_image.dart';
import '../../components/backdrop.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/link_section.dart';
import '../../components/load_view.dart';
import '../../components/reading_page.dart';
import '../../components/room.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../components/split_page.dart';
import '../../components/spoken_heading.dart';
import '../../components/theme_media.dart';
import '../../components/whole_words.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../details/related_sections.dart';
import '../details/story.dart';
import '../details/under_sky.dart';
import '../item_menu.dart';
import '../play_item.dart';
import 'music_list_view.dart';
import 'song_list.dart';
import 'song_sections.dart';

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

  /// Above the songs, where everything is as high as it needs to be.
  static const _headPhoto = 130.0;
  static const _gap = 14.0;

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

  void _playFrom(int index) => unawaited(_music.playAll(widget.page.songs, start: index));

  void _openMenu(int index) => unawaited(showItemMenu(context, widget.page.songs[index], pageId: _artist.id));

  List<RowAction> _actions() =>
      pageActions(context, _artist, isMoreIconOnly: true, special: queueActions(context, _artist), [
        if (widget.page.songs.isNotEmpty && canPlayItem(context, _artist)) ...[
          PageAction(
            RowAction(
              label: t('play'),
              icon: AppIcons.play,
              isMain: true,
              onSelect: () => unawaited(_music.play(_artist)),
            ),
          ),
          PageAction(
            RowAction(
              label: t('shuffle'),
              icon: AppIcons.shuffle,
              onSelect: () => unawaited(_music.play(_artist, isShuffled: true)),
            ),
          ),
          PageAction(
            RowAction(label: t('instant_mix'), icon: AppIcons.mix, onSelect: () => unawaited(_music.playMix(_artist))),
          ),
        ],
        // Below the songs there is a way to it as well, where there is no room for the button.
        if (widget.page.songs.isNotEmpty)
          PageAction(RowAction(label: t('all_songs'), icon: AppIcons.queue, onSelect: _openSongs), isLater: true),
        PageAction(favoriteButton(context, _artist, isIconOnly: true), entry: favoriteAction(context, _artist)),
      ]);

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final isAmple = Room.of(context).isAmple;
    return Stack(
      children: [
        Positioned.fill(child: Backdrop(artwork: _artist.backdrop)),
        Positioned.fill(child: ThemeMedia(item: _artist)),
        Positioned.fill(
          child: SectionColumn(
            peek: 60,
            isLazy: !isAmple,
            startId: 'actions',
            sections: [
              if (isAmple) Section(id: 'actions', height: _headingHeight, builder: _buildHeading) else ..._tops(),
              if (!isAmple)
                ..._songLines()
              else if (page.songs.isNotEmpty)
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

  /// Everything above the songs, each as high as it needs to be.
  List<Section> _tops() => [
    Section.flowing(id: 'heading', canFocus: _hasStory, builder: (node, {required isAutofocused}) => _buildHead(node)),
    Section.flowing(
      id: 'actions',
      isAttached: true,
      builder: (node, {required isAutofocused}) => Padding(
        padding: Room.marginsOf(context).copyWith(bottom: _gap),
        child: ButtonRow(kind: RowKind.actions, focusNode: node, isAutofocused: isAutofocused, actions: _actions()),
      ),
    ),
  ];

  bool get _hasStory => _artist.overview?.isNotEmpty ?? false;

  Widget _buildHead(FocusNode node) => Padding(
    padding: Room.marginsOf(context, inset: Story.inset).copyWith(bottom: _hasStory ? 6 : _gap),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        _underPicture(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Story.inset),
            child: SplitHead(
              picture: (widest) => _photo(min(_headPhoto, widest)),
              words: SpokenHeading(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    WholeWords(_artist.name ?? '', style: TextStyles.display, maxLines: 3),
                    if (_artist.genres.isNotEmpty) Text(_genres, style: TextStyles.small),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_hasStory)
          Story(
            text: _artist.overview,
            lineCount: Room.of(context).isLow ? 2 : 3,
            focusNode: node,
            onSelect: () => openReadingPage(
              context,
              title: _artist.name ?? '',
              children: [Text(_artist.overview!, style: TextStyles.body)],
            ),
          ),
      ],
    ),
  );

  /// Without one there is nothing to be seen above the photo.
  Widget _underPicture(Widget head) => _artist.backdrop == null
      ? Padding(
          padding: EdgeInsets.only(top: Room.of(context).titleTop),
          child: head,
        )
      : UnderSky(child: head);

  String get _genres => _artist.genres.take(3).join(', ');

  Widget _photo(double size) => ClipOval(
    child: SizedBox.square(
      dimension: size,
      child: ArtworkImage(artwork: _artist.poster, width: size, icon: AppIcons.person),
    ),
  );

  /// The first songs as lines of the page, and the way to all of them.
  List<Section> _songLines() {
    final songs = widget.page.songs;
    return [
      if (songs.isNotEmpty) ...[
        Section(
          id: 'songs',
          height: ShelfTitle.heightOf(context),
          canFocus: false,
          builder: (_, {required isAutofocused}) => ShelfTitle(t('songs'), isActive: false),
        ),
        ...songSections(
          context,
          songs: [...songs.take(_shownSongs)],
          hasArtists: false,
          hasAlbums: true,
          onSelect: _playFrom,
          onHold: _openMenu,
        ),
        if (songs.length > _shownSongs && Room.of(context).isNarrow)
          linkSection(context, id: 'all-songs', text: t('all_songs'), onSelect: _openSongs),
        Section(
          id: 'songs-end',
          height: _gap,
          canFocus: false,
          builder: (_, {required isAutofocused}) => const SizedBox(),
        ),
      ],
    ];
  }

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
                _photo(_photoSize),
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
                          Text(_genres, style: TextStyles.small),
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
          ButtonRow(kind: RowKind.actions, focusNode: node, isAutofocused: isAutofocused, actions: _actions()),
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
          onSelect: _playFrom,
          onHold: _openMenu,
        ),
      ),
    ],
  );
}
