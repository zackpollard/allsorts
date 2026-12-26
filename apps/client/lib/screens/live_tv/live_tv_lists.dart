import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/item_grid.dart';
import '../../components/observe.dart';
import '../../components/pull_to_load.dart';
import '../../components/option_menu.dart';
import '../../components/room.dart';
import '../../components/spoken_heading.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import 'live_tv_texts.dart';

void openProgrammeList(BuildContext context, ProgrammeShelf shelf) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(_ProgrammeListScreen(shelf: shelf))));

void openRecordingList(BuildContext context) => unawaited(
  Navigator.of(context).push(
    screenRoute<void>(
      _LiveTvList(title: t('recorded'), list: (liveTv) => liveTv.listRecordings(), emptyMessage: t('recordings_empty')),
    ),
  ),
);

/// All coming programmes of a sort, in the order and of the genre someone wants.
class _ProgrammeListScreen extends StatefulWidget {
  const _ProgrammeListScreen({required this.shelf});

  final ProgrammeShelf shelf;

  @override
  State<_ProgrammeListScreen> createState() => _ProgrammeListScreenState();
}

class _ProgrammeListScreenState extends State<_ProgrammeListScreen> {
  late final LiveTv _liveTv = SessionScope.of(context).liveTv;
  late ProgrammeQuery _query = _newQuery();
  late final Future<List<String>> _genres = _liveTv.getGenres(_query);

  /// The server takes long to look through everything it knows.
  ProgrammeQuery _newQuery() {
    final now = _liveTv.now();
    return ProgrammeQuery(shelf: widget.shelf, from: now, to: now.add(programmeListReach));
  }

  Future<void> _chooseSort() async {
    final chosen = await showOptions(
      context,
      title: t('sort'),
      selected: _query.sort,
      options: [for (final sort in ProgrammeSort.values) Option(value: sort, label: _describe(sort))],
    );
    if (chosen != null && mounted) {
      setState(() => _query = _query.copyWith(sort: chosen.value));
    }
  }

  Future<void> _chooseGenre() async {
    List<Option<String?>> list(List<String> genres) => [
      Option(value: null, label: t('genres_all')),
      for (final genre in genres) Option(value: genre, label: genre),
    ];
    final logger = ServicesScope.of(context).logger;
    final chosen = await showOptions(
      context,
      title: t('genres'),
      selected: _query.genre,
      options: list([?_query.genre]),
      update: _genres.then(
        list,
        onError: (Object error, StackTrace stack) {
          logger.error('Could not get the genres', error, stack);
          return list([?_query.genre]);
        },
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _query = _query.copyWith(genre: () => chosen.value));
    }
  }

  static String _describe(ProgrammeSort sort) => switch (sort) {
    ProgrammeSort.start => t('sort_start'),
    ProgrammeSort.name => t('sort_name'),
    ProgrammeSort.rating => t('sort_rating'),
    ProgrammeSort.age => t('sort_age_rating'),
    ProgrammeSort.released => t('sort_released'),
    ProgrammeSort.runtime => t('sort_runtime'),
  };

  @override
  Widget build(BuildContext context) => _LiveTvList(
    id: (_query.sort, _query.genre),
    title: describeProgrammes(widget.shelf),
    list: (liveTv) => liveTv.listProgrammes(_query),
    emptyMessage: _query.genre == null ? t('programmes_empty') : t('list_no_match'),
    // What is on now comes in the order the server thinks best, and all at once.
    actions: widget.shelf == ProgrammeShelf.onNow
        ? const []
        : [
            RowAction(
              label: '${t('sort')}: ${_describe(_query.sort)}',
              icon: AppIcons.sort,
              onSelect: () => unawaited(_chooseSort()),
            ),
            RowAction(
              label: _query.genre ?? t('genres_all'),
              icon: AppIcons.filter,
              isOn: _query.genre != null,
              onSelect: () => unawaited(_chooseGenre()),
            ),
          ],
  );
}

/// A page with a long list about live TV.
class _LiveTvList extends StatefulWidget {
  const _LiveTvList({
    required this.title,
    required this.list,
    this.id,
    required this.emptyMessage,
    this.actions = const [],
  });

  final String title;
  final PagedList<BaseItemDto> Function(LiveTv liveTv) list;

  /// Another one asks for [list] again.
  final Object? id;
  final String emptyMessage;
  final List<RowAction> actions;

  @override
  State<_LiveTvList> createState() => _LiveTvListState();
}

class _LiveTvListState extends State<_LiveTvList> {
  late final Session _session = SessionScope.of(context);
  late PagedList<BaseItemDto> _items = widget.list(_session.liveTv);
  final _grid = FocusNode();
  final _bar = FocusNode();
  late final List<void Function()> _stops;

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.liveTv.revision.listen((_) => _items.refresh()),
      _session.library.revision.listen((_) => _items.refresh()),
    ];
  }

  @override
  void didUpdateWidget(_LiveTvList old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      _items = widget.list(_session.liveTv);
    }
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _grid.dispose();
    _bar.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _grid.hasFocus && widget.actions.isNotEmpty:
        _bar.requestFocus();
      case RemoteKey.down when _bar.hasFocus:
        _grid.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: Room.of(context).titleTop),
          Padding(
            padding: Room.marginsOf(context),
            child: Row(
              spacing: 26,
              children: [
                Expanded(
                  child: Row(
                    spacing: 26,
                    children: [
                      Flexible(
                        child: Text(
                          widget.title,
                          style: TextStyles.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.actions.isNotEmpty) ButtonRow(focusNode: _bar, actions: widget.actions),
                    ],
                  ),
                ),
                Observe(
                  _items.revision,
                  builder: (_, _) => SpokenAside(
                    child: Text(_items.total == null ? '' : plural('items', _items.total!), style: TextStyles.small),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: PullToLoad(
              onLoad: () => _items.renew(),
              child: ItemGrid(
                items: _items,
                shape: CardShape.wide,
                focusNode: _grid,
                isAutofocused: true,
                emptyMessage: widget.emptyMessage,
                onSelect: (item) => openItem(context, item),
                onHold: (item) => unawaited(showItemMenu(context, item)),
                onPlay: (item) => playWithKey(context, item),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
