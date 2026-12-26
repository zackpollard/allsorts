import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/edges.dart';
import '../../components/observe.dart';
import '../../components/panel.dart';
import '../../components/pressable.dart';
import '../../components/row_pull.dart';
import '../../components/row_taking.dart';
import '../../components/sheet.dart';
import '../../components/spoken_heading.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import 'music_menu.dart';
import 'song_list.dart';

/// The queue as a sheet, or at the side of a page that is wide enough for that. It goes away with the last song.
Future<void> showQueue(BuildContext context) {
  return Navigator.of(context).push(OverRoute((_) => const _QueueSheet(), from: context));
}

class _QueueSheet extends StatefulWidget {
  const _QueueSheet();

  @override
  State<_QueueSheet> createState() => _QueueSheetState();
}

class _QueueSheetState extends State<_QueueSheet> {
  late final QueuePlayer _player = SessionScope.of(context).player;
  final _songs = FocusNode();
  final _foot = FocusNode();

  @override
  void dispose() {
    _songs.dispose();
    _foot.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    final next = switch (press.key) {
      RemoteKey.down when _songs.hasFocus && _foot.context != null => _foot,
      RemoteKey.up when _foot.hasFocus => _songs,
      _ => null,
    };
    next?.requestFocus();
    return next != null;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: Panel(
      title: null,
      foot: Observe(_player.queue.state, builder: _buildFoot),
      child: QueuePanel(
        player: _player,
        focusNode: _songs,
        onSelect: (entry) => unawaited(_player.goTo(entry)),
        titleStyle: TextStyles.title,
        isPassing: true,
      ),
    ),
  );

  /// What can be done with all of it. That is nothing for the last file of a book.
  Widget _buildFoot(BuildContext context, QueueState state) {
    final PlayQueue queue = _player.queue;
    final actions = [
      if (state.current?.item.isSong ?? false) ...[
        RowAction(label: t('shuffle'), icon: AppIcons.shuffle, isOn: state.isShuffled, onSelect: queue.toggleShuffle),
        RowAction(
          id: 'repeat',
          label: describeRepeat(state.repeat).label,
          word: t('repeat'),
          icon: describeRepeat(state.repeat).icon,
          isOn: state.repeat != RepeatMode.repeatNone,
          onSelect: () => queue.setRepeat(state.repeat.after),
        ),
      ],
      for (final action in wholeQueueActions(context)) action.toButton(),
    ];
    return actions.isEmpty ? const SizedBox() : ButtonRow(kind: RowKind.tiles, focusNode: _foot, actions: actions);
  }
}

/// How the queue goes on at its end, in words and as a sign.
({String label, IconData icon}) describeRepeat(RepeatMode repeat) => switch (repeat) {
  RepeatMode.repeatAll => (label: t('repeat_all'), icon: AppIcons.repeat),
  RepeatMode.repeatOne => (label: t('repeat_song'), icon: AppIcons.repeatOne),
  _ => (label: t('repeat_off'), icon: AppIcons.repeat),
};

/// What plays now and next, for music as well as for videos. Everything in it can be started, moved and taken out.
class QueuePanel extends StatefulWidget {
  const QueuePanel({
    super.key,
    required this.player,
    required this.onSelect,
    this.focusNode,
    this.onLeave,
    this.titleStyle,
    this.isPassing = false,
  });

  final QueuePlayer player;
  final ValueChanged<QueueEntry> onSelect;

  /// Without one it is the only thing on screen, and takes the remote at once.
  final FocusNode? focusNode;

  /// Called when the remote wants to go back to the buttons, where there are some beside it.
  final VoidCallback? onLeave;
  final TextStyle? titleStyle;

  /// Whether it is an [OverRoute] over the page. Then it takes the remote at once, and leaves when nothing plays any more.
  final bool isPassing;

  @override
  State<QueuePanel> createState() => _QueuePanelState();
}

class _QueuePanelState extends State<QueuePanel> {
  /// How far the channel keys carry a song, about as many as fit on the screen.
  static const _rowsPerPage = 6;

  late final PlayQueue _queue = widget.player.queue;
  late final FocusNode _focusNode = widget.focusNode ?? FocusNode();
  late final void Function() _stop;
  late final _highlight = ValueNotifier(_queue.state.value.index);
  late PagedList<BaseItemDto> _songs = _newSongs();
  late List<QueueEntry> _entries = _queue.state.value.entries;

  /// The entry under a finger, which has its place in the queue only once that lets go.
  String? _pulledId;

  /// What was taken out by a finger just now, and what brings it back.
  ({String name, VoidCallback? undo})? _taken;
  Timer? _undoing;

  /// The entry being carried to another place, and where it came from.
  String? _movingId;
  int _movedFrom = 0;

  /// Whether the remote is in here, also while a menu is open over it.
  bool get _isInUse => _focusNode.enclosingScope?.focusedChild == _focusNode;

  int get _movingIndex => _indexOf(_movingId);

  int _indexOf(String? id) => _entries.indexWhere((entry) => entry.id == id);

  @override
  void initState() {
    super.initState();
    _stop = _queue.state.listen(_onQueue);
    _highlight.addListener(_onHighlight);
  }

  @override
  void dispose() {
    _stop();
    _undoing?.cancel();
    _highlight.dispose();
    if (widget.focusNode == null) {
      _focusNode.dispose();
    }
    super.dispose();
  }

  PagedList<BaseItemDto> _newSongs() => PagedList.of([for (final entry in _entries) entry.item]);

  /// The highlight stays on its song, and follows the music while the remote is elsewhere.
  void _onQueue(QueueState queue) {
    if (widget.isPassing && queue.current == null) {
      return (ModalRoute.of(context)! as OverRoute<Object?>).leave();
    }

    final held = _entries.elementAtOrNull(_highlight.value)?.id;
    setState(() {
      if (_pulledId != null || _entries != queue.entries) {
        _entries = _pulledId == null ? queue.entries : _withPulled(queue.entries);
        _songs = _newSongs();
      }
      _movingId = _movingIndex < 0 ? null : _movingId;
    });
    final index = _isInUse || _pulledId != null ? _indexOf(held) : queue.index;
    _highlight.value = index < 0 ? min(_highlight.value, max(0, _entries.length - 1)) : index;
  }

  bool _onLift(int index) {
    if (_movingId != null) {
      return false;
    }

    _pulledId = _entries[index].id;
    return true;
  }

  /// The others make room for the one under the finger.
  void _onHighlight() {
    final from = _pulledId == null ? -1 : _indexOf(_pulledId);
    if (from >= 0 && from != _highlight.value) {
      setState(() {
        _entries = _withPulled(_entries);
        _songs = _newSongs();
      });
    }
  }

  /// The entries with the pulled one at the highlight. It may have left the queue.
  List<QueueEntry> _withPulled(List<QueueEntry> entries) {
    final from = entries.indexWhere((entry) => entry.id == _pulledId);
    final moved = [...entries];
    if (from >= 0) {
      final pulled = moved.removeAt(from);
      moved.insert(min(_highlight.value, moved.length), pulled);
    }
    return moved;
  }

  void _drop() {
    final id = _pulledId!;
    final to = _highlight.value;
    _pulledId = null;
    if (_queue.state.value.entries.elementAtOrNull(to)?.id != id) {
      _queue.move(id, to);
    }
  }

  void _dropNowhere() {
    _pulledId = null;
    if (mounted) {
      _onQueue(_queue.state.value);
    }
  }

  void _take(int index) {
    final entry = _entries[index];
    final undo = _queue.takeOut(entry.id);
    _undoing?.cancel();
    _undoing = Timer(undoDuration, () => setState(() => _taken = null));
    setState(() => _taken = (name: entry.item.name ?? '', undo: undo));
  }

  void _undo() {
    _undoing?.cancel();
    _taken?.undo?.call();
    setState(() => _taken = null);
  }

  void _pickUp(QueueEntry entry) => setState(() {
    _movingId = entry.id;
    _movedFrom = _movingIndex;
    _highlight.value = _movedFrom;
  });

  void _putDown() => setState(() => _movingId = null);

  void _putBack() {
    _queue.move(_movingId!, _movedFrom);
    _putDown();
  }

  bool _onPress(RemotePress press) {
    if (_movingId case final String id) {
      switch (press.key) {
        case RemoteKey.up:
          _carry(id, -1);
        case RemoteKey.down:
          _carry(id, 1);
        case RemoteKey.channelUp:
          _carry(id, -_rowsPerPage);
        case RemoteKey.channelDown:
          _carry(id, _rowsPerPage);
        case RemoteKey.select || RemoteKey.left || RemoteKey.right:
          if (!press.isRepeat) {
            _putDown();
          }
        case _:
          return false;
      }
      return true;
    }

    if (press.key != RemoteKey.left || widget.onLeave == null) {
      return false;
    }

    widget.onLeave!();
    return true;
  }

  void _carry(String id, int step) => _queue.move(id, (_movingIndex + step).clamp(0, _entries.length - 1));

  Future<void> _openMenu(int index) async {
    final entry = _entries.elementAtOrNull(index);
    if (entry == null || _movingId != null) {
      return;
    }

    final item = entry.item;
    final isCurrent = entry == _queue.state.value.current;
    final actions = [
      if (!isCurrent) ...[
        ItemAction(label: t('play'), icon: AppIcons.play, onSelect: () => widget.player.goTo(entry)),
        ItemAction(label: t('play_after_this'), icon: AppIcons.next, onSelect: () => _moveNext(entry)),
      ],
      if (_entries.length > 1)
        ItemAction(label: t('move'), icon: AppIcons.move, onSelect: () => mounted ? _pickUp(entry) : null),
      if (!isCurrent)
        ItemAction(label: t('queue_remove'), icon: AppIcons.close, onSelect: () => _queue.remove(entry.id)),
    ];
    if (!item.isHeard) {
      // Everything else there is for a title leads to a page, which would cover the video.
      return showActionMenu(context, title: item.name ?? '', actions: [...actions, ?clearQueueAction(context)]);
    }

    await showItemMenu(
      context,
      item,
      pageId: item.id,
      special: [
        ...actions,
        favoriteAction(context, item, onSelect: () => SessionScope.of(context).music.toggleFavorite(item)),
        ...wholeQueueActions(context),
      ],
    );
  }

  void _moveNext(QueueEntry entry) {
    final from = _entries.indexWhere((other) => other.id == entry.id);
    final current = _queue.state.value.index;
    _queue.move(entry.id, from < current ? current : current + 1);
  }

  /// Where this is, or how to move something. A sheet says how much there is.
  String _describe(QueueState queue) {
    if (_movingId != null) {
      return t('move_help');
    }

    if (!widget.isPassing) {
      return t('queue_position', {'number': queue.index + 1, 'count': _entries.length});
    }

    final length = _entries.fold(Duration.zero, (sum, entry) => sum + (entry.item.runtime ?? Duration.zero));
    return [
      plural(_entries.every((entry) => entry.item.isSong) ? 'song_count' : 'items', _entries.length),
      if (length > Duration.zero) formatRuntime(length),
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final queue = _queue.state.value;
    final list = SongList(
      songs: _songs,
      highlight: _highlight,
      playingIndex: _indexOf(queue.current?.id),
      movingIndex: _movingId == null ? null : _movingIndex,
      focusNode: _focusNode,
      isAutofocused: widget.focusNode == null || widget.isPassing,
      isFitted: widget.isPassing,
      onPress: _onPress,
      onSelect: (index) => widget.onSelect(_entries[index]),
      onHold: (index) => unawaited(_openMenu(index)),
      pull: _entries.length < 2 ? null : RowPull(onLift: _onLift, onDrop: _drop, onCancel: _dropNowhere),
      taking: RowTaking(
        idOf: (index) => _entries[index].id == queue.current?.id ? null : _entries[index].id,
        onTake: _take,
      ),
      padding: const EdgeInsets.only(bottom: 20),
    );
    return PopScope(
      canPop: _movingId == null,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : _putBack(),
      child: Column(
        mainAxisSize: widget.isPassing ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SongRow.inset, 0, SongRow.inset, 10),
            child: SpokenHeading(
              child: Row(
                spacing: 14,
                children: [
                  Text(t('queue'), style: widget.titleStyle ?? TextStyles.heading),
                  Expanded(
                    child: Text(
                      _describe(queue),
                      style: TextStyles.small,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Flexible(
            fit: widget.isPassing ? FlexFit.loose : FlexFit.tight,
            child: Stack(
              children: [
                list,
                if (_taken case (:final name, :final undo))
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8 + WithinEdges.lowerOf(context),
                    child: _Taken(name: name, onUndo: undo == null ? null : _undo),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Says what a finger has taken out of the queue, with a word to undo it.
class _Taken extends StatelessWidget {
  const _Taken({required this.name, required this.onUndo});

  final String name;

  /// Null where someone else decides what is in the queue.
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      constraints: const BoxConstraints(minHeight: fingerRoom),
      padding: const EdgeInsetsDirectional.only(start: 16),
      decoration: BoxDecoration(color: Palette.surfaceRaised, borderRadius: BorderRadius.circular(Sizes.radius)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              t('taken_out', {'name': name}),
              style: TextStyles.small.copyWith(color: Palette.text),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (onUndo case final VoidCallback onUndo)
            Pressable(
              onPress: onUndo,
              child: Semantics(
                button: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  child: Text(t('undo'), style: TextStyles.label.copyWith(color: Palette.accent)),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
