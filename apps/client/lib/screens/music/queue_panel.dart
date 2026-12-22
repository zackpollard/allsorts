import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import 'music_menu.dart';
import 'song_list.dart';

/// What plays now and next, for music as well as for videos. Everything in it can be started, moved and taken out.
class QueuePanel extends StatefulWidget {
  const QueuePanel({
    super.key,
    required this.player,
    required this.onSelect,
    this.focusNode,
    this.onLeave,
    this.titleStyle,
  });

  final QueuePlayer player;
  final ValueChanged<QueueEntry> onSelect;

  /// Without one it is the only thing on screen, and takes the remote at once.
  final FocusNode? focusNode;

  /// Called when the remote wants to go back to the buttons, where there are some beside it.
  final VoidCallback? onLeave;
  final TextStyle? titleStyle;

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

  /// The entry being carried to another place, and where it came from.
  String? _movingId;
  int _movedFrom = 0;

  /// Whether the remote is in here, also while a menu is open over it.
  bool get _isInUse => _focusNode.enclosingScope?.focusedChild == _focusNode;

  int get _movingIndex => _entries.indexWhere((entry) => entry.id == _movingId);

  @override
  void initState() {
    super.initState();
    _stop = _queue.state.listen(_onQueue);
  }

  @override
  void dispose() {
    _stop();
    _highlight.dispose();
    if (widget.focusNode == null) {
      _focusNode.dispose();
    }
    super.dispose();
  }

  PagedList<BaseItemDto> _newSongs() => PagedList.of([for (final entry in _queue.state.value.entries) entry.item]);

  /// The highlight stays on its song, and follows the music while the remote is elsewhere.
  void _onQueue(QueueState queue) {
    final held = _entries.elementAtOrNull(_highlight.value)?.id;
    setState(() {
      if (_entries != queue.entries) {
        _entries = queue.entries;
        _songs = _newSongs();
      }
      _movingId = _movingIndex < 0 ? null : _movingId;
    });
    final index = _isInUse ? _entries.indexWhere((entry) => entry.id == held) : queue.index;
    _highlight.value = index < 0 ? min(_highlight.value, max(0, _entries.length - 1)) : index;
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

  @override
  Widget build(BuildContext context) {
    final queue = _queue.state.value;
    return PopScope(
      canPop: _movingId == null,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : _putBack(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SongRow.inset, 0, SongRow.inset, 10),
            child: Row(
              spacing: 14,
              children: [
                Text(t('queue'), style: widget.titleStyle ?? TextStyles.heading),
                Expanded(
                  child: Text(
                    _movingId == null
                        ? t('queue_position', {'number': queue.index + 1, 'count': _entries.length})
                        : t('move_help'),
                    style: TextStyles.small,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SongList(
              songs: _songs,
              highlight: _highlight,
              playingIndex: queue.index,
              movingIndex: _movingId == null ? null : _movingIndex,
              focusNode: _focusNode,
              isAutofocused: widget.focusNode == null,
              onPress: _onPress,
              onSelect: (index) => widget.onSelect(_entries[index]),
              onHold: (index) => unawaited(_openMenu(index)),
              padding: const EdgeInsets.only(bottom: 20),
            ),
          ),
        ],
      ),
    );
  }
}
