import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/room.dart';
import '../../components/row_list.dart';
import '../../components/row_pull.dart';
import '../../components/split_page.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../attempt.dart';
import '../downloads/here_sign.dart';
import '../item_menu.dart';
import '../play_item.dart';
import '../text_entry_screen.dart';
import 'playlist_sharing.dart';

/// Everything in a playlist, in its order. Select plays from there on.
class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

typedef _Loaded = ({BaseItemDto playlist, PlaylistAccess access, PagedList<BaseItemDto> entries});

class _PlaylistScreenState extends State<PlaylistScreen> {
  /// The entries around this one are fetched first, so nothing goes blank when the playlist changes.
  int _around = 0;

  Future<_Loaded> _load() async {
    final session = SessionScope.of(context);
    final entries = session.playlists.entries(widget.playlistId);
    final [playlist as BaseItemDto, access as PlaylistAccess, _] = await Future.wait<Object?>([
      session.library.getItem(widget.playlistId),
      session.playlists.getAccess(widget.playlistId),
      entries.ensure(_around),
    ]);
    if (entries.failure case final Exception failure) {
      throw failure;
    }

    return (playlist: playlist, access: access, entries: entries);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: LoadView(
      reloadOn: SessionScope.of(context).library.revision,
      load: _load,
      builder: (context, loaded) => Observe(
        loaded.entries.revision,
        builder: (context, _) => _PlaylistView(
          playlist: loaded.playlist,
          access: loaded.access,
          entries: loaded.entries,
          onHighlight: (index) => _around = index,
        ),
      ),
    ),
  );
}

class _PlaylistView extends StatefulWidget {
  const _PlaylistView({required this.playlist, required this.access, required this.entries, required this.onHighlight});

  final BaseItemDto playlist;
  final PlaylistAccess access;
  final PagedList<BaseItemDto> entries;
  final ValueChanged<int> onHighlight;

  @override
  State<_PlaylistView> createState() => _PlaylistViewState();
}

/// An entry on its way to another place. It stays there while the server hears of it.
typedef _Move = ({int from, int to, bool isDropped});

class _PlaylistViewState extends State<_PlaylistView> with FollowsDownloads {
  static const _wide = Size(142, 80);
  static const _square = Size.square(64);

  /// In a list longer than this, moving something to one of its ends by hand takes too many presses.
  static const _short = 10;

  final _actionsNode = FocusNode();
  final _rowsNode = FocusNode();
  int _index = 0;
  _Move? _move;

  /// Whether a finger has it by its grip.
  bool _isPulled = false;

  /// Set while the server moves an entry. Until then the list only looks as if that were done.
  Completer<void>? _placing;

  String get _id => widget.playlist.id!;

  @override
  BaseItemDto get followed => widget.playlist;

  int get _total => widget.entries.total ?? 0;

  bool get _isMoving => _move != null && !_move!.isDropped;

  bool get _isMusic => widget.playlist.isHeard;

  @override
  void didUpdateWidget(_PlaylistView old) {
    super.didUpdateWidget(old);
    if (old.entries == widget.entries) {
      return;
    }

    _index = _index.clamp(0, _total == 0 ? 0 : _total - 1);
    // Someone else changed the playlist, so the entry may not be where it was taken from.
    final isSame = _isMoving && old.entries[_move!.from]?.id == widget.entries[_move!.from]?.id;
    if (!isSame) {
      _endMove();
    }
  }

  void _endMove() {
    _move = null;
    _isPulled = false;
    _placing?.complete();
    _placing = null;
  }

  @override
  void dispose() {
    _actionsNode.dispose();
    _rowsNode.dispose();
    super.dispose();
  }

  /// Which entry is shown at a place, as one of them may be on its way.
  int _sourceOf(int place) {
    final move = _move;
    if (move == null) {
      return place;
    }

    final (:from, :to, isDropped: _) = move;
    if (place == to) {
      return from;
    }

    if (place >= from && place < to) {
      return place + 1;
    }

    return place <= from && place > to ? place - 1 : place;
  }

  BaseItemDto? _entryAt(int place) => widget.entries[_sourceOf(place)];

  void _highlight(int index) {
    widget.onHighlight(index);
    unawaited(widget.entries.retry(_sourceOf(index)));
    setState(() {
      _index = index;
      if (_isMoving) {
        _move = (from: _move!.from, to: index, isDropped: false);
      }
    });
  }

  /// Whether an entry can go elsewhere. Someone else may have changed the playlist while its menu was open.
  bool _canMove(BaseItemDto entry) => _move == null && widget.entries[_index]?.id == entry.id;

  void _lift(BaseItemDto entry) {
    if (_canMove(entry)) {
      setState(() => _move = (from: _index, to: _index, isDropped: false));
    }
  }

  Future<void> _send(BaseItemDto entry, {required int to}) => _canMove(entry) ? _place(_index, to) : Future.value();

  Size get _pictureSize => PictureRow.fitPicture(context, _isMusic ? _square : _wide);

  String get _moveHelp => t(Hands.areFingers(context) ? 'move_help_fingers' : 'move_help');

  void _cancelMove() => setState(() {
    _index = _move?.from ?? _index;
    _endMove();
  });

  /// For a finger, which goes on moving it.
  bool _liftAt(int index) {
    if (_move != null || widget.entries[index] == null) {
      return false;
    }

    widget.onHighlight(index);
    setState(() {
      _index = index;
      _move = (from: index, to: index, isDropped: false);
      _isPulled = true;
    });
    return true;
  }

  Future<void> _drop() {
    final (:from, :to, isDropped: _) = _move!;
    return from == to ? Future.sync(_cancelMove) : _place(from, to);
  }

  /// Puts an entry in another place, where the highlight goes with it.
  Future<void> _place(int from, int to) async {
    final playlists = SessionScope.of(context).playlists;
    final itemId = widget.entries[from]!.id!;
    widget.onHighlight(to);
    _placing = Completer();
    setState(() {
      _index = to;
      _move = (from: from, to: to, isDropped: true);
    });
    final isDone = await attempt(context, () => playlists.move(_id, itemId: itemId, from: from, to: to));
    if (!isDone && mounted) {
      _cancelMove();
    }
  }

  void _onSelect(int index) => unawaited(_isMoving ? _drop() : _playFrom(index));

  Future<void> _playFrom(int index) async {
    final Session(:music, :lineups) = SessionScope.of(context);
    final place = _placing == null ? index : await _findPlaced(index);
    if (place != null && mounted) {
      notePlaylist(context, widget.playlist);
      await (_isMusic
          ? music.playFrom(widget.entries, place)
          : playLineup(context, lineups.inPlaylist(_id, index: place)));
    }
  }

  /// Where the entry shown at [index] is once the server is done moving. Null when someone went elsewhere or chose
  /// something else meanwhile.
  Future<int?> _findPlaced(int index) async {
    final player = SessionScope.of(context).player;
    final page = ModalRoute.of(context);
    final asked = player.ask();
    final id = _entryAt(index)?.id;
    await _placing!.future;
    if (!mounted || asked != player.asked.value || !(page?.isCurrent ?? true)) {
      return null;
    }

    return widget.entries[index]?.id == id ? index : widget.entries.find((entry) => entry.id == id, near: index);
  }

  bool _onPlayKey(int index) {
    if (_isMoving || SessionScope.of(context).isAnythingOn) {
      return false;
    }

    unawaited(_playFrom(index));
    return true;
  }

  void _onHold(int index) {
    final entry = _entryAt(index);
    if (entry == null) {
      return;
    }

    final playlists = SessionScope.of(context).playlists;
    unawaited(
      showItemMenu(
        context,
        entry,
        special: [
          if (canPlayItem(context, entry))
            ItemAction(label: t('play_from_here'), icon: AppIcons.playlist, onSelect: () => _playFrom(index)),
          if (widget.access.canEdit) ...[
            if (_total > 1) ItemAction(label: t('move'), icon: AppIcons.move, onSelect: () => _lift(entry)),
            if (_total > _short && index > 0)
              ItemAction(label: t('move_to_top'), icon: AppIcons.moveToTop, onSelect: () => _send(entry, to: 0)),
            if (_total > _short && index < _total - 1)
              ItemAction(
                label: t('move_to_end'),
                icon: AppIcons.moveToEnd,
                onSelect: () => _send(entry, to: _total - 1),
              ),
            ItemAction(
              label: t('remove_from_playlist'),
              icon: AppIcons.playlistRemove,
              onSelect: () => attempt(context, () => playlists.remove(_id, itemId: entry.id!, index: index)),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _rename() async {
    final playlists = SessionScope.of(context).playlists;
    final old = widget.playlist.name ?? '';
    final name = (await enterText(context, title: t('playlist_name'), initial: old))?.trim();
    if (name != null && name.isNotEmpty && name != old && mounted) {
      await attempt(context, () => playlists.rename(_id, name));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_isMoving,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        _cancelMove();
      }
    },
    child: SplitPage(
      picture: ArtworkImage(
        artwork: widget.playlist.poster,
        width: Room.of(context).square.width,
        icon: AppIcons.playlist,
      ),
      pictureSize: Room.of(context).square,
      kicker: t('playlist'),
      title: widget.playlist.name ?? '',
      facts: [
        plural('items', _total),
        if (widget.playlist.runtime case final Duration runtime when runtime > Duration.zero) formatRuntime(runtime),
      ].join(' · '),
      note: takenNote,
      actions: _actions(),
      actionsNode: _actionsNode,
      onPlay: () => playWithKey(context, widget.playlist),
      rowsNode: _rowsNode,
      isAutofocused: _total == 0,
      instead: _total > 0
          ? null
          : Center(
              child: Text(
                t(widget.access.canEdit ? 'playlist_empty' : 'nothing_in_it'),
                style: TextStyles.heading,
                textAlign: TextAlign.center,
              ),
            ),
      rows: (_) => _rows(),
    ),
  );

  List<RowAction> _actions() {
    // Beside the list it is in the menu, as on a TV.
    final hasHeart = Room.of(context).isNarrow;
    return pageActions(
      context,
      widget.playlist,
      [
        if (_total > 0 && canPlayItem(context, widget.playlist)) ...[
          PageAction(RowAction(label: t('play'), icon: AppIcons.play, isMain: true, onSelect: () => _playFrom(0))),
          PageAction(
            RowAction(
              label: t('shuffle'),
              icon: AppIcons.shuffle,
              onSelect: () => unawaited(shuffleItem(context, widget.playlist)),
            ),
          ),
        ],
        ?downloadPageAction(context, widget.playlist),
        if (hasHeart)
          PageAction(favoriteButton(context, widget.playlist), entry: favoriteAction(context, widget.playlist)),
      ],
      special: [
        if (!hasHeart) favoriteAction(context, widget.playlist),
        if (widget.access.canEdit) ...[
          ItemAction(label: t('rename'), icon: AppIcons.edit, onSelect: _rename),
          ItemAction(
            label: t('playlist_access'),
            icon: AppIcons.group,
            onSelect: () => openPlaylistSharing(context, widget.playlist),
          ),
        ],
      ],
    );
  }

  /// While an entry is moved, the rest of the page is out of reach.
  Widget _rows() => RemoteArea(
    canFocus: false,
    onPress: (_) => _isMoving,
    child: RowList(
      count: _total,
      index: _index,
      extent: PictureRow.extentOf(context, _pictureSize),
      focusNode: _rowsNode,
      isAutofocused: true,
      onMove: _highlight,
      onSelect: _onSelect,
      onHold: _isMoving ? null : _onHold,
      onMore: _isMoving ? _onSelect : _onHold,
      onPlay: _onPlayKey,
      pull: widget.access.canEdit && _total > 1
          ? RowPull(
              onLift: _liftAt,
              onDrop: () => _isMoving ? unawaited(_drop()) : null,
              onCancel: () => mounted ? _cancelMove() : null,
            )
          : null,
      builder: (context, index, {required isFocused}) {
        unawaited(widget.entries.ensure(_sourceOf(index)));
        return _row(_entryAt(index), isFocused: isFocused, isLifted: _isMoving && index == _move!.to);
      },
    ),
  );

  Widget _row(BaseItemDto? entry, {required bool isFocused, required bool isLifted}) {
    final size = _pictureSize;
    if (entry == null) {
      return PictureRow(
        picture: const ColoredBox(color: Palette.surface),
        pictureSize: size,
        title: '',
        isFocused: isFocused,
      );
    }

    final length = switch (entry.runtime) {
      null => null,
      final Duration runtime => _isMusic ? formatClock(runtime) : formatRuntime(runtime),
    };
    // Beside a wide picture there is no room for both ends of a line, nor beside what fingers have there.
    final isTight = Room.of(context).isNarrow && (!_isMusic || Hands.canTouch(context));
    final (:title, :detail) = entry.type == BaseItemKind.audio
        ? (title: entry.name ?? '', detail: [...entry.artists.take(2), ?entry.album].join(' · '))
        : captionAnywhere(entry);
    return PictureRow(
      picture: ItemPicture(item: entry, artwork: _isMusic ? entry.poster : entry.wide, width: size.width),
      pictureSize: size,
      title: title,
      detail: isLifted && !_isPulled ? _moveHelp : [?detail, if (isTight) ?length].join(' · '),
      trailing: isTight ? null : length,
      isFocused: isFocused,
      isLifted: isLifted,
    );
  }
}
