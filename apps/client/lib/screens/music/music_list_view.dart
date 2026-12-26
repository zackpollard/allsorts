import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/item_grid.dart';
import '../../components/kept_page.dart';
import '../../components/letter_rail.dart';
import '../../components/observe.dart';
import '../../components/pull_to_load.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/tabbed_view.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../attempt.dart';
import '../choosing.dart';
import '../filter_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import '../under_title.dart';
import 'music_sort.dart';
import 'song_list.dart';

/// A list of music as a screen of its own.
class MusicListScreen extends StatefulWidget {
  const MusicListScreen({super.key, required this.query, required this.title, this.whole});

  final MusicQuery query;
  final String title;
  final BaseItemDto? whole;

  @override
  State<MusicListScreen> createState() => _MusicListScreenState();
}

class _MusicListScreenState extends State<MusicListScreen> {
  final _content = PageNode();

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  /// On a small page its name stands beside the way back, as that of a library does.
  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    return ColoredBox(
      color: Palette.background,
      child: UnderTitle(
        room.isTight ? widget.title : null,
        node: _content,
        child: Padding(
          padding: EdgeInsets.only(top: room.isTight ? room.topBar : room.titleTop),
          child: MusicListView(
            query: widget.query,
            title: room.isTight ? null : widget.title,
            whole: widget.whole,
            focusNode: _content,
          ),
        ),
      ),
    );
  }
}

/// Albums, artists, songs, playlists or genres, with ways to order and narrow them down above.
class MusicListView extends StatefulWidget {
  const MusicListView({super.key, required this.query, this.title, this.whole, this.focusNode});

  /// Where the list starts. The viewer can change its order and filters.
  final MusicQuery query;
  final String? title;

  /// What all of this belongs to, such as a genre. Unless these are songs themselves, Play then plays that.
  final BaseItemDto? whole;

  /// Where focus goes when coming from the navigation above.
  final FocusNode? focusNode;

  @override
  State<MusicListView> createState() => _MusicListViewState();
}

class _MusicListViewState extends State<MusicListView> {
  /// Fewer than this are found by looking.
  static const _lettersFrom = 40;

  late final Session _session = SessionScope.of(context);
  late final _sort = _session.musicLibrary.sortOf(widget.query.parentId, _kind);
  late final _isReversed = _session.musicLibrary.isReversed(widget.query.parentId, _kind);

  /// Kept for the lists of a library, as with those of films.
  late final Setting<FilterChoices>? _choices = switch (widget.query.parentId) {
    final String id => _session.preferences.listChoices('$id-${_kind.name}'),
    null => null,
  };
  late final FilterOptions _options = _session.musicLibrary.filterOptions(widget.query);
  final _ownListNode = FocusNode();
  final _toolsNode = FocusNode();
  final _letterNode = FocusNode();
  final _grid = GlobalKey<ItemGridState>();
  final _choosing = GlobalKey<ChoosingState>();
  late final ChosenTitles? _chosen = newChosenTitles(context);

  /// The letter that the names in sight begin with.
  final _here = ValueNotifier<String?>(null);
  late MusicQuery _query = _kind.sorts.isEmpty
      ? widget.query.copyWith(choices: _choices?.value)
      : widget.query.copyWith(sort: _sort.value, isReversed: _isReversed.value, choices: _choices?.value);
  late PagedList<BaseItemDto> _items = _session.musicLibrary.list(_query);
  late final void Function() _stopLibrary;

  MusicKind get _kind => widget.query.kind;

  FocusNode get _listNode => widget.focusNode ?? _ownListNode;

  bool get _isNarrowed => !_query.choices.isEmpty || _query.startsWith != null;

  bool get _hasLetters {
    final isLong = _letterNode.hasFocus || _query.startsWith != null || (_items.total ?? 0) >= _lettersFrom;
    return _kind.hasLetters && isLong;
  }

  @override
  void initState() {
    super.initState();
    _stopLibrary = _session.library.revision.listen((_) => KeptPage.whenShown(context, _refresh));
  }

  @override
  void dispose() {
    _stopLibrary();
    _ownListNode.dispose();
    _toolsNode.dispose();
    _letterNode.dispose();
    _here.dispose();
    super.dispose();
  }

  /// A random list would be another one each time.
  void _refresh() {
    if (_query.sort != MusicSort.random) {
      _items.refresh();
    }
  }

  void _show(MusicQuery query) {
    if (query.choices != _query.choices || query.startsWith != _query.startsWith) {
      _choosing.currentState?.beginAnew();
    }
    setState(() {
      _query = query;
      _items = _session.musicLibrary.list(query);
      _here.value = null;
    });
  }

  Future<void> _chooseSort() async {
    final chosen = await chooseMusicSort(context, _query);
    if (chosen != null && mounted) {
      _sort.value = chosen.sort;
      _isReversed.value = chosen.isReversed;
      // In the order of names, letters are places in the whole list.
      _show(chosen.isInNameOrder ? chosen.copyWith(startsWith: () => null) : chosen);
    }
  }

  /// Goes to where a letter starts, or shows nothing else in a list that is not in the order of names.
  void _onLetter(String? letter) {
    if (letter == null || !_query.isInNameOrder) {
      return _show(_query.copyWith(startsWith: () => letter));
    }

    unawaited(attempt(context, () async => _grid.currentState?.goTo(_session.musicLibrary.findLetter(_query, letter))));
  }

  Future<void> _chooseFilters() => showFilterMenu(
    context,
    groups: _kind.filterGroups,
    choices: _query.choices,
    options: _options,
    count: _session.musicLibrary.choiceCount(_query, known: _items.total),
    onChanged: _filter,
  );

  void _filter(FilterChoices choices) {
    _show(_query.copyWith(choices: choices));
    _choices?.value = choices;
  }

  void _reset() {
    _show(_query.copyWith(choices: const FilterChoices(), startsWith: () => null));
    _choices?.value = const FilterChoices();
  }

  /// A list of songs plays as it is on screen, also when it is narrowed down.
  void _play() {
    final music = _session.music;
    unawaited(_kind == MusicKind.songs ? music.playFrom(_items, 0) : music.play(widget.whole!));
  }

  void _shuffle() {
    final music = _session.music;
    unawaited(switch (widget.whole) {
      _ when _kind == MusicKind.songs => music.playShuffled(_query),
      final BaseItemDto whole => music.play(whole, isShuffled: true),
      null => music.playShuffled(MusicQuery(MusicKind.songs, parentId: _query.parentId)),
    });
  }

  void _playMix() => unawaited(_session.music.playMix(widget.whole!));

  List<RowAction> _tools() {
    final hasSongs = (_items.total ?? 0) > 0;
    // Playing all of a genre is not what a narrowed list says.
    final isPlayable = _kind == MusicKind.songs || (widget.whole != null && !_isNarrowed);
    final isTight = _areToolsInList;
    final starts = [
      if (hasSongs && isPlayable)
        RowAction(label: t('play'), icon: AppIcons.play, isIconOnly: isTight, onSelect: _play),
      // Mixing all songs of the library is only what a list of albums says when all of them are there.
      if (hasSongs && (isPlayable || (_kind == MusicKind.albums && !_isNarrowed)))
        RowAction(label: t('shuffle'), icon: AppIcons.shuffle, isIconOnly: isTight, onSelect: _shuffle),
      if (hasSongs && widget.whole != null && !_isNarrowed)
        RowAction(label: t('instant_mix'), icon: AppIcons.mix, isIconOnly: isTight, onSelect: _playMix),
    ];
    // On a small page as in every other library.
    return isTight ? [..._ways(), ...starts] : [...starts, ..._ways()];
  }

  /// How the list is ordered and narrowed down.
  List<RowAction> _ways() {
    final filters = _query.choices.count;
    final order = describeMusicSort(_query.sort);
    return [
      if (_kind.sorts.isNotEmpty)
        RowAction(
          label: '${t('sort')}: $order',
          word: _areToolsInList ? order : null,
          icon: _query.sort == MusicSort.random
              ? AppIcons.sort
              : (_query.order == SortOrder.ascending ? AppIcons.ascending : AppIcons.descending),
          onSelect: () => unawaited(_chooseSort()),
        ),
      if (_kind.filterGroups.isNotEmpty)
        RowAction(
          label: filters == 0 ? t('filter') : t('filter_count', {'count': filters}),
          icon: AppIcons.filter,
          isOn: filters > 0,
          onSelect: () => unawaited(_chooseFilters()),
        ),
    ];
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when (_listNode.hasFocus || _letterNode.hasFocus) && _toolsNode.context != null:
        _toolsNode.requestFocus();
      case RemoteKey.down when _toolsNode.hasFocus:
        _listNode.requestFocus();
      case RemoteKey.right when _listNode.hasFocus && _hasLetters:
        _letterNode.requestFocus();
      // The top of a long list can be far away.
      case RemoteKey.left
          when _listNode.hasFocus && _kind == MusicKind.songs && _toolsNode.context != null && !_areToolsInList:
        _toolsNode.requestFocus();
      case RemoteKey.left when _letterNode.hasFocus:
        _listNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.title case final String title)
          Padding(
            padding: Room.marginsOf(context).copyWith(bottom: 16),
            child: Text(title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        if (!_areToolsInList) Observe(_items.revision, builder: (_, _) => _bar()),
        Expanded(
          child: Choosing(
            key: _choosing,
            chosen: _chosen,
            items: _items,
            child: _withLetters(PullToLoad(onLoad: () => _items.renew(), child: _content())),
          ),
        ),
      ],
    ),
  );

  /// On a small page the tools go up with the list.
  bool get _areToolsInList => Room.of(context).isTight;

  /// They need all of a narrow page. On a low one the letters need all of their height, and the tools do not.
  bool get _hasToolsAboveLetters => _areToolsInList && Room.of(context).isNarrow;

  Widget? _head() => _areToolsInList ? Observe(_items.revision, builder: (_, _) => _buildHead()) : null;

  /// The number of titles is beside the title of the page, see [TitleCount].
  Widget _buildHead() {
    final tools = _tools();
    if (tools.isEmpty) {
      return const SizedBox();
    }

    final head = Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ToolLine(
        child: ButtonRow(focusNode: _toolsNode, inset: 12, actions: tools),
      ),
    );
    // Above the letters it has the room that the cards leave for them.
    return _hasToolsAboveLetters ? MediaQuery(data: MediaQuery.of(context), child: head) : head;
  }

  Widget _bar() {
    final tools = _tools();
    if (tools.isEmpty) {
      return const SizedBox();
    }

    final total = _items.total ?? 0;
    return Padding(
      padding: Room.marginsOf(context).copyWith(bottom: 16),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: ButtonRow(focusNode: _toolsNode, actions: tools),
            ),
          ),
          if (total > 0)
            Text(plural(_kind == MusicKind.songs ? 'song_count' : 'items', total), style: TextStyles.small),
        ],
      ),
    );
  }

  Widget _withLetters(Widget list) => Observe(
    _items.revision,
    builder: (_, _) => TitleCount(
      _items.total,
      child: WithLetters(
        letters: _hasLetters
            ? LetterRail(
                selected: _query.startsWith,
                focusNode: _letterNode,
                here: _query.isInNameOrder && Hands.canTouch(context) ? _here : null,
                isInOrder: _query.isInNameOrder,
                onSelect: _onLetter,
              )
            : null,
        top: _hasToolsAboveLetters ? fingerRoom * RoomText.growthOf(context) : 0,
        child: list,
      ),
    ),
  );

  Widget _content() {
    final emptyMessage = _isNarrowed ? t('list_no_match') : null;
    final emptyAction = _isNarrowed ? RowAction(label: t('filter_reset'), onSelect: _reset) : null;
    if (_kind == MusicKind.songs) {
      return SongList(
        key: ObjectKey(_items),
        songs: _items,
        focusNode: _listNode,
        isAutofocused: true,
        // Where both share a line, the one that all of these are by only takes room.
        hasArtists: Room.of(context).isAmple || widget.query.artistId == null,
        hasAlbums: true,
        emptyMessage: emptyMessage,
        emptyAction: emptyAction,
        head: _head(),
        chosen: _chosen,
        onSelect: _onSong,
        onHold: _onSongHeld,
      );
    }

    return ItemGrid(
      key: _grid,
      items: _items,
      shape: switch (_kind) {
        MusicKind.artists || MusicKind.albumArtists => CardShape.round,
        MusicKind.genres => CardShape.wide,
        _ => CardShape.square,
      },
      focusNode: _listNode,
      isAutofocused: true,
      emptyMessage: emptyMessage,
      emptyAction: emptyAction,
      onSelect: (item) => _choosing.currentState!.select(item, (item) => openItem(context, item)),
      onHold: (item) => unawaited(_choosing.currentState!.hold(item)),
      onPlay: (item) => playWithKey(context, item),
      onPlace: Hands.canTouch(context) ? (item) => _here.value = letterOf(item.name ?? '') : null,
      head: _head(),
      chosen: _chosen,
    );
  }

  void _onSong(int index) {
    void play() => unawaited(_session.music.playFrom(_items, index));
    final song = _items[index];
    song == null ? play() : _choosing.currentState!.select(song, (_) => play());
  }

  void _onSongHeld(int index) {
    if (_items[index] case final BaseItemDto song) {
      unawaited(_choosing.currentState!.hold(song));
    }
  }
}
