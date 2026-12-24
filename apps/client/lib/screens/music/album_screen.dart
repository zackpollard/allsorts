import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/edges.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/room.dart';
import '../../components/section_column.dart';
import '../../components/theme_media.dart';
import '../../components/tv_canvas.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../details/related_sections.dart';
import '../item_menu.dart';
import '../play_item.dart';
import 'cover.dart';
import 'song_list.dart';

/// An album: its cover and what to do with it on one side, its tracks on the other, related music below.
class AlbumScreen extends StatelessWidget {
  const AlbumScreen({super.key, required this.albumId});

  final String albumId;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        load: () => session.musicLibrary.getAlbum(albumId),
        reloadOn: session.library.revision,
        builder: (context, page) => _AlbumView(page: page),
      ),
    );
  }
}

class _AlbumView extends StatefulWidget {
  const _AlbumView({required this.page});

  final AlbumPage page;

  @override
  State<_AlbumView> createState() => _AlbumViewState();
}

class _AlbumViewState extends State<_AlbumView> {
  /// Leaves room for the sign of what is playing.
  static const _top = 80.0;
  static const _coverSize = 300.0;
  static const _leastCover = 120.0;
  static const _sideWidth = 360.0;
  static const _height = 640.0;

  late final MusicPlayer _music = SessionScope.of(context).music;

  /// On the song that plays, if it is one of these.
  late final _highlight = ValueNotifier(max(0, _tracks.indexWhere((track) => track.id == _music.song.value?.id)));
  late PagedList<BaseItemDto> _songs = PagedList.of(widget.page.tracks);
  final _buttonsNode = FocusNode();
  final _tracksNode = FocusNode();

  /// The side the remote was on last, to come back to from below.
  late FocusNode _side = _buttonsNode;
  int _button = 0;

  BaseItemDto get _album => widget.page.album;

  List<BaseItemDto> get _tracks => widget.page.tracks;

  @override
  void initState() {
    super.initState();
    for (final node in [_buttonsNode, _tracksNode]) {
      node.addListener(() => _side = node.hasFocus ? node : _side);
    }
  }

  @override
  void didUpdateWidget(_AlbumView old) {
    super.didUpdateWidget(old);
    if (old.page != widget.page) {
      _songs = PagedList.of(widget.page.tracks);
    }
  }

  @override
  void dispose() {
    _highlight.dispose();
    _buttonsNode.dispose();
    _tracksNode.dispose();
    super.dispose();
  }

  List<RowAction> _actions() => [
    if (_tracks.isNotEmpty && canPlayItem(context, _album)) ...[
      RowAction(label: t('play'), icon: AppIcons.play, onSelect: () => unawaited(_music.playAll(_tracks))),
      RowAction(
        label: t('shuffle'),
        icon: AppIcons.shuffle,
        isIconOnly: true,
        onSelect: () => unawaited(_music.play(_album, isShuffled: true)),
      ),
      RowAction(
        label: t('instant_mix'),
        icon: AppIcons.mix,
        isIconOnly: true,
        onSelect: () => unawaited(_music.playMix(_album)),
      ),
    ],
    favoriteButton(context, _album, isIconOnly: true),
    ?moreAction(context, _album, special: queueActions(context, _album), isIconOnly: true),
  ];

  @override
  Widget build(BuildContext context) {
    final AlbumPage(:moreFromArtist, :videos, :similar) = widget.page;
    return Stack(
      children: [
        Positioned.fill(
          child: BehindEdges(child: CoverGlow(artwork: _album.poster)),
        ),
        Positioned.fill(child: ThemeMedia(item: _album)),
        Positioned.fill(
          child: SectionColumn(
            peek: 60,
            sections: [
              Section(id: 'album', height: _height, builder: _buildAlbum),
              if (moreFromArtist.isNotEmpty)
                itemSection(
                  context,
                  id: 'artist',
                  title: t('more_from', {'artist': _album.mainArtist?.name ?? ''}),
                  items: moreFromArtist,
                  shape: CardShape.square,
                ),
              if (videos.isNotEmpty)
                itemSection(context, id: 'videos', title: t('music_videos'), items: videos, shape: CardShape.wide),
              if (similar.isNotEmpty)
                itemSection(
                  context,
                  id: 'similar',
                  title: t('more_like_this'),
                  items: similar,
                  shape: CardShape.square,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAlbum(FocusNode node, {required bool isAutofocused}) {
    final actions = _actions();
    final room = Room.of(context);
    return RemoteArea(
      focusNode: node,
      onPress: (_) => false,
      // Only a way in from the shelves below.
      onFocusChange: (_) => node.hasPrimaryFocus ? (_tracks.isEmpty ? _buttonsNode : _side).requestFocus() : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(start: Room.marginsOf(context).start, top: _top, end: 30),
            child: SizedBox(
              // The songs need some room as well.
              width: room.isLow ? min(_sideWidth, MediaQuery.sizeOf(context).width * 0.4) : _sideWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Cover(item: _album, size: max(_leastCover, _coverSize - TvCanvas.missingHeight(context) / 2)),
                  const SizedBox(height: 22),
                  Text(_album.name ?? '', style: TextStyles.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text(
                    _album.artistLine,
                    style: TextStyles.heading.copyWith(color: Palette.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(_facts().join('   '), style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 20),
                  ButtonRow(
                    focusNode: _buttonsNode,
                    isAutofocused: isAutofocused,
                    actions: actions,
                    onHighlight: (index) => _button = index,
                    onPress: (press) {
                      if (press.key != RemoteKey.right || _button < actions.length - 1 || _tracks.isEmpty) {
                        return false;
                      }

                      _tracksNode.requestFocus();
                      return true;
                    },
                  ),
                ],
              ),
            ),
          ),
          Expanded(child: _buildTracks()),
        ],
      ),
    );
  }

  Widget _buildTracks() {
    if (_tracks.isEmpty) {
      return Center(child: Text(t('library_empty'), style: TextStyles.heading));
    }

    return SongList(
      songs: _songs,
      highlight: _highlight,
      focusNode: _tracksNode,
      isNumbered: true,
      hasArtists: hasGuests(_album, _tracks),
      headings: {
        for (final MapEntry(key: index, value: disc) in mapDiscs(_tracks).entries) index: t('disc', {'number': disc}),
      },
      padding: Room.marginsOf(context, inset: SongRow.inset).copyWith(start: 0, top: _top, bottom: 30),
      onSelect: (index) => unawaited(_music.playAll(_tracks, start: index)),
      onHold: (index) => unawaited(showItemMenu(context, _tracks[index], pageId: _album.id)),
      onPress: (press) {
        if (press.key != RemoteKey.left) {
          return false;
        }

        _buttonsNode.requestFocus();
        return true;
      },
    );
  }

  List<String> _facts() {
    final length = _tracks.fold(Duration.zero, (sum, track) => sum + (track.runtime ?? Duration.zero));
    return [
      if (_album.productionYear case final int year) '$year',
      plural('song_count', _tracks.length),
      if (length > Duration.zero) formatRuntime(length),
      ?_album.genres.firstOrNull,
    ];
  }
}
