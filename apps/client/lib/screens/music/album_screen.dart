import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/edges.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../components/section_column.dart';
import '../../components/split_page.dart';
import '../../components/spoken_heading.dart';
import '../../components/theme_media.dart';
import '../../components/tv_canvas.dart';
import '../../components/whole_words.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../details/related_sections.dart';
import '../downloads/here_sign.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import 'cover.dart';
import 'song_list.dart';
import 'song_sections.dart';

/// An album: its cover and what to do with it on one side, its tracks on the other, related music below. Where that
/// leaves the tracks too little, everything is below each other.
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

class _AlbumViewState extends State<_AlbumView> with FollowsDownloads {
  /// Leaves room for the sign of what is playing.
  static const _top = 80.0;
  static const _coverSize = 300.0;
  static const _leastCover = 120.0;
  static const _sideWidth = 360.0;
  static const _height = 640.0;
  static const _peek = 60.0;

  /// The most of the cover above the tracks, and the gap after those.
  static const _headCover = 220.0;
  static const _end = 20.0;
  static const _emptyHeight = 120.0;

  late final MusicPlayer _music = SessionScope.of(context).music;

  /// On the song that plays, if it is one of these.
  late final ValueNotifier<int> _highlight;
  late PagedList<BaseItemDto> _songs = PagedList.of(widget.page.tracks);
  final _buttonsNode = FocusNode();
  final _tracksNode = FocusNode();

  /// The tracks stay where they were when a tablet is turned.
  final _columnKey = GlobalKey();

  /// The side the remote was on last, to come back to from below.
  late FocusNode _side = _buttonsNode;
  int _button = 0;

  BaseItemDto get _album => widget.page.album;

  @override
  BaseItemDto get followed => _album;

  List<BaseItemDto> get _tracks => widget.page.tracks;

  @override
  void initState() {
    super.initState();
    _highlight = ValueNotifier(max(0, _tracks.indexWhere((track) => track.id == _music.song.value?.id)));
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

  List<RowAction> _actions() {
    final canPlay = _tracks.isNotEmpty && canPlayItem(context, _album);
    return pageActions(context, _album, isMoreIconOnly: true, special: queueActions(context, _album), [
      if (canPlay) ...[
        PageAction(
          RowAction(
            label: t('play'),
            icon: AppIcons.play,
            isMain: true,
            onSelect: () => unawaited(_music.playAll(_tracks)),
          ),
        ),
        PageAction(
          RowAction(
            label: t('shuffle'),
            icon: AppIcons.shuffle,
            isIconOnly: true,
            onSelect: () => unawaited(_music.play(_album, isShuffled: true)),
          ),
        ),
      ],
      ?downloadPageAction(context, _album),
      if (canPlay)
        PageAction(
          isLater: downloadAction(context, _album) != null,
          RowAction(
            label: t('instant_mix'),
            icon: AppIcons.mix,
            isIconOnly: true,
            onSelect: () => unawaited(_music.playMix(_album)),
          ),
        ),
      PageAction(favoriteButton(context, _album, isIconOnly: true), entry: favoriteAction(context, _album)),
    ]);
  }

  void _playFrom(int index) => unawaited(_music.playAll(_tracks, start: index));

  void _openMenu(int index) => unawaited(showItemMenu(context, _tracks[index], pageId: _album.id));

  Map<int, String> get _headings => {
    for (final MapEntry(key: index, value: disc) in mapDiscs(_tracks).entries) index: t('disc', {'number': disc}),
  };

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: BehindEdges(child: CoverGlow(artwork: _album.poster)),
      ),
      Positioned.fill(child: ThemeMedia(item: _album)),
      Positioned.fill(
        child: switch (Room.of(context)) {
          Room(isAmple: false) => _buildBelowEachOther(),
          // A finger pulls all of the page, and not a list in the middle of it.
          _ when Hands.canTouch(context) => _buildInTwoColumns(),
          _ => SectionColumn(
            peek: _peek,
            sections: [
              Section(id: 'album', height: _height, builder: _buildAlbum),
              ..._related(),
            ],
          ),
        },
      ),
    ],
  );

  List<Section> _related() {
    final AlbumPage(:moreFromArtist, :videos, :similar) = widget.page;
    return [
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
        itemSection(context, id: 'similar', title: t('more_like_this'), items: similar, shape: CardShape.square),
    ];
  }

  Widget _buildBelowEachOther() => SectionColumn(
    key: _columnKey,
    isLazy: true,
    peek: _peek,
    sections: [
      Section.flowing(id: 'head', builder: _buildHead),
      ..._songLines(),
      ..._related(),
    ],
  );

  Widget _buildHead(FocusNode node, {required bool isAutofocused}) => Padding(
    padding: Room.marginsOf(context).copyWith(top: Room.of(context).titleTop, bottom: 14),
    child: SplitHead(
      picture: (widest) => Cover(item: _album, size: min(_headCover, widest)),
      words: SpokenHeading(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WholeWords(_album.name ?? '', style: TextStyles.title, maxLines: 3),
            const SizedBox(height: 4),
            _buildArtist(),
            const SizedBox(height: 4),
            Text(_facts().join(' · '), style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
            if (takenNote case final String note) Text(note, style: TextStyles.small),
          ],
        ),
      ),
      actions: ButtonRow(kind: RowKind.actions, focusNode: node, isAutofocused: isAutofocused, actions: _actions()),
    ),
  );

  /// Leads there under a finger or a mouse. For the remote that is under More.
  Widget _buildArtist() {
    final line = Text(_album.artistLine, style: TextStyles.heading, maxLines: 2, overflow: TextOverflow.ellipsis);
    return switch (_album.mainArtist) {
      NameGuidPair(:final String id, :final name) => Semantics(
        button: true,
        child: Pressable(
          onPress: () => openItem(context, BaseItemDto.of(id: id, type: BaseItemKind.musicArtist, name: name)),
          child: line,
        ),
      ),
      _ => line,
    };
  }

  /// The tracks as lines of the page.
  List<Section> _songLines() => [
    if (_tracks.isEmpty)
      Section(id: 'none', height: _emptyHeight, canFocus: false, builder: (_, {required isAutofocused}) => _empty())
    else
      ...songSections(
        context,
        songs: _tracks,
        isNumbered: true,
        hasArtists: hasGuests(_album, _tracks),
        headings: _headings,
        onSelect: _playFrom,
        onHold: _openMenu,
      ),
    _gap('end', _end),
  ];

  static Section _gap(String id, double height) =>
      Section(id: id, height: height, canFocus: false, builder: (_, {required isAutofocused}) => const SizedBox());

  Widget _buildInTwoColumns() => RemoteArea(
    canFocus: false,
    onPress: (press) {
      if (press.key != RemoteKey.left || !_tracksNode.hasFocus) {
        return false;
      }

      _buttonsNode.requestFocus();
      return true;
    },
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          primary: false,
          padding: EdgeInsetsDirectional.only(
            start: Room.marginsOf(context).start,
            top: _top,
            bottom: WithinEdges.lowerOf(context) + _end,
          ),
          child: SizedBox(width: _sideWidth, child: _buildSide(isAutofocused: true)),
        ),
        Expanded(
          child: SectionColumn(
            key: _columnKey,
            firstNode: _tracksNode,
            isAutofocused: false,
            isLazy: true,
            peek: _peek,
            sections: [_gap('top', _top), ..._songLines(), ..._related()],
          ),
        ),
      ],
    ),
  );

  Widget _buildAlbum(FocusNode node, {required bool isAutofocused}) {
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
              width: _sideWidth,
              child: _buildSide(isAutofocused: isAutofocused),
            ),
          ),
          Expanded(child: _buildTracks()),
        ],
      ),
    );
  }

  Widget _buildSide({required bool isAutofocused}) {
    final actions = _actions();
    return Column(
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
        if (takenNote case final String note) Text(note, style: TextStyles.small),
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
    );
  }

  Widget _empty() => Center(child: Text(t('library_empty'), style: TextStyles.heading));

  Widget _buildTracks() {
    if (_tracks.isEmpty) {
      return _empty();
    }

    return SongList(
      songs: _songs,
      highlight: _highlight,
      focusNode: _tracksNode,
      isNumbered: true,
      hasArtists: hasGuests(_album, _tracks),
      headings: _headings,
      padding: Room.marginsOf(context, inset: SongRow.inset).copyWith(start: 0, top: _top, bottom: 30),
      onSelect: _playFrom,
      onHold: _openMenu,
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
