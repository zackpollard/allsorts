import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/edges.dart';
import '../components/item_card.dart';
import '../components/item_grid.dart';
import '../components/letter_rail.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/room.dart';
import '../components/setting_list.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../input/scrolling.dart';
import '../scope.dart';
import '../theme.dart';
import 'attempt.dart';
import 'filter_menu.dart';
import 'item_menu.dart';
import 'open_item.dart';
import 'play_item.dart';
import 'screen_corner.dart';

/// A long list of items as a grid, with its orders and filters above and the alphabet beside it.
class ItemListView extends StatefulWidget {
  const ItemListView({
    super.key,
    required this.query,
    this.shape = CardShape.poster,
    this.focusNode,
    this.title,
    required this.top,
    this.settingsName,
    this.onSearch,
  });

  /// Where the list starts. The viewer can change its order and filters.
  final ItemQuery query;

  /// The cards that suit the list. The viewer can choose wide ones instead.
  final CardShape shape;

  /// Where focus goes when coming from the navigation above.
  final FocusNode? focusNode;

  /// Shown when this is a screen of its own.
  final String? title;

  /// Room for whatever is above.
  final double top;

  /// What the viewer's choices for this list are kept under. Without it they last as long as the list is open.
  final String? settingsName;

  /// Offers to search in what the list is from.
  final VoidCallback? onSearch;

  @override
  State<ItemListView> createState() => _ItemListViewState();
}

class _ItemListViewState extends State<ItemListView> {
  /// Fewer than this are found by looking.
  static const _lettersFrom = 40;

  late final Session _session = SessionScope.of(context);
  late final Library _library = _session.library;
  late final ListSettings? _settings = switch (widget.settingsName) {
    final String name => ListSettings(profile: _session.profile, preferences: _session.preferences, name: name),
    null => null,
  };
  late final FilterOptions _options = _library.filterOptions(widget.query);
  late final Observable<bool> _isWide = Observable(_settings?.isWide ?? widget.shape == CardShape.wide);
  late final Observable<bool> _hasTitles = _settings?.hasTitles ?? Observable(true);
  late final List<void Function()> _stops;
  final _highlighted = ValueNotifier<BaseItemDto?>(null);
  final _ownGridNode = FocusNode();
  final _barNode = FocusNode();
  final _letterNode = FocusNode();
  final _grid = GlobalKey<ItemGridState>();
  late ItemQuery _query = _settings?.restore(widget.query) ?? widget.query;
  late PagedList<BaseItemDto> _items = switch (widget.settingsName) {
    final String name => _session.keptLists.take(name, _query) ?? _library.list(_query),
    null => _library.list(_query),
  };
  late void Function() _stopItems;
  bool _isGathering = false;
  Exception? _playFailure;

  FocusNode get _gridNode => widget.focusNode ?? _ownGridNode;

  CardShape get _shape {
    if (_isWide.value) {
      return CardShape.wide;
    }

    return widget.shape == CardShape.wide ? CardShape.poster : widget.shape;
  }

  bool get _isAscending => _query.direction == SortOrder.ascending;

  /// Names of episodes start with their number, so letters would find nothing.
  bool get _hasLetters {
    final isLong = _letterNode.hasFocus || _query.startsWith != null || (_items.total ?? 0) >= _lettersFrom;
    return isLong && _query.term == null && _query.kinds.singleOrNull != BaseItemKind.episode;
  }

  /// A folder of books has nothing to play.
  bool get _canPlay =>
      _query.playable != null &&
      (_items.total ?? 0) > 0 &&
      _items[0]?.type != BaseItemKind.book &&
      _session.profile.canPlayMedia;

  /// Whether select does something in the grid. An empty list has nothing to highlight there.
  bool get _hasStop => _items.total != 0 || _items.failure != null || _canReset;

  bool get _canReset => !_query.choices.isEmpty || _query.startsWith != null;

  @override
  void initState() {
    super.initState();
    _stops = [
      _library.revision.listen((_) => _items.refresh()),
      _isWide.listen((isWide) => setState(() => _settings?.isWide = isWide)),
      _hasTitles.listen((_) => setState(() {})),
    ];
    _stopItems = _listenToItems();
    _gridNode.addListener(_leaveEmptyGrid);
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _stopItems();
    if (widget.settingsName case final String name) {
      _session.keptLists.keep(name, _query, _items);
    }
    _gridNode.removeListener(_leaveEmptyGrid);
    _highlighted.dispose();
    _ownGridNode.dispose();
    _barNode.dispose();
    _letterNode.dispose();
    super.dispose();
  }

  void Function() _listenToItems() => _items.revision.listen((_) => _leaveEmptyGrid());

  void _leaveEmptyGrid() {
    if (_gridNode.hasFocus && !_hasStop) {
      _barNode.requestFocus();
    }
  }

  void _show(ItemQuery query) {
    _stopItems();
    setState(() {
      _query = query;
      _items = _library.list(query);
      _playFailure = null;
    });
    _stopItems = _listenToItems();
  }

  void _filter(FilterChoices choices) {
    _show(_query.copyWith(choices: choices));
    _settings?.saveChoices(_query);
  }

  void _reset() {
    _filter(const FilterChoices());
    if (_query.startsWith != null) {
      _show(_query.copyWith(startsWith: () => null));
    }
  }

  /// Choosing the order in force turns it around.
  Future<void> _chooseSort() async {
    final choice = await showOptions(
      context,
      title: t('sort'),
      selected: _query.sort,
      options: [
        for (final sort in _query.sorts)
          Option(
            value: sort,
            label: t('sort_${keyOf(sort)}'),
            detail: sort == _query.sort && sort != ItemSort.random ? t('sort_turn') : null,
          ),
      ],
    );
    if (choice == null || !mounted) {
      return;
    }

    final query = choice.value == _query.sort
        ? _query.copyWith(order: _isAscending ? SortOrder.descending : SortOrder.ascending)
        : _query.copyWith(sort: choice.value);
    // In the order of names, letters are places in the whole list.
    _show(query.isInNameOrder ? query.copyWith(startsWith: () => null) : query);
    _settings?.saveOrder(_query);
  }

  /// Goes to where a letter starts, or shows nothing else in a list that is not in the order of names.
  void _onLetter(String? letter) {
    if (letter == null || !_query.isInNameOrder) {
      return _show(_query.copyWith(startsWith: () => letter));
    }

    unawaited(attempt(context, () async => _grid.currentState?.goTo(_library.findLetter(_query, letter))));
  }

  Future<void> _chooseFilters() => showFilterMenu(
    context,
    groups: _query.filterGroups,
    choices: _query.choices,
    options: _options,
    onChanged: _filter,
  );

  Future<void> _chooseLook() => showPanel<void>(
    context,
    title: t('view'),
    builder: (_) => SettingList(
      rows: [
        SettingRow.flag(_isWide, label: t('view_wide')),
        SettingRow.flag(_hasTitles, label: t('view_titles')),
      ],
    ),
  );

  /// Gathers the items first, because the player wants to know all of them.
  Future<void> _play({required bool isShuffled}) async {
    if (_isGathering) {
      return;
    }

    final playable = _query.playable!;
    final logger = ServicesScope.of(context).logger;
    final page = ModalRoute.of(context);
    setState(() {
      _isGathering = true;
      _playFailure = null;
    });
    Exception? failure;
    try {
      // What is on screen may be in a random order, so play that rather than ask for another.
      final items = playable == _query && !isShuffled
          ? await _items.take(queueLimit)
          : await _library.getPlayable(isShuffled ? playable.copyWith(sort: ItemSort.random) : playable);
      // Someone may have gone elsewhere meanwhile.
      if (mounted && (page?.isCurrent ?? true)) {
        unawaited(_session.player.playAll(items, isShuffled: isShuffled));
      }
    } on Exception catch (error, stack) {
      logger.error('Could not play the list', error, stack);
      failure = error;
    }
    if (mounted) {
      setState(() {
        _isGathering = false;
        _playFailure = failure;
      });
    }
  }

  Future<void> _surprise() async {
    if (_isGathering) {
      return;
    }

    final page = ModalRoute.of(context);
    _isGathering = true;
    BaseItemDto? title;
    await attempt(context, () async => title = await _library.getSurprise(_query));
    _isGathering = false;
    // Someone may have gone elsewhere meanwhile.
    if (title case final BaseItemDto title when mounted && (page?.isCurrent ?? true)) {
      openItem(context, title);
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _gridNode.hasFocus || _letterNode.hasFocus:
        _barNode.requestFocus();
      case RemoteKey.down when _barNode.hasFocus:
        if (_hasStop) {
          _gridNode.requestFocus();
        }
      case RemoteKey.right when _gridNode.hasFocus && _hasLetters:
        _letterNode.requestFocus();
      case RemoteKey.left when _letterNode.hasFocus:
        _gridNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  String? get _emptyMessage {
    if (_canReset) {
      return t('list_no_match');
    }

    return _query.filters.contains(ItemFilter.isFavorite) ? t('favorites_hint') : null;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: widget.top),
        Padding(
          padding: Room.marginsOf(context),
          child: Observe(_items.revision, builder: (_, _) => _bar()),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: ItemGrid(
                  key: _grid,
                  items: _items,
                  shape: _shape,
                  hasTitles: _hasTitles.value,
                  focusNode: _gridNode,
                  isAutofocused: true,
                  emptyMessage: _emptyMessage,
                  emptyAction: _canReset ? RowAction(label: t('filter_reset'), onSelect: _reset) : null,
                  onHighlight: (item) => _highlighted.value = item,
                  onSelect: (item) => openItem(context, item),
                  onHold: (item) => unawaited(showItemMenu(context, item)),
                  onPlay: (item) => playWithKey(context, item),
                ),
              ),
              PositionedDirectional(
                top: 0,
                bottom: 20 + WithinEdges.lowerOf(context),
                // The bar of the list is outside of it.
                end: ServicesScope.of(context).platform.isAtDesk ? ListBehavior.barRoom : 4,
                child: Observe(
                  _items.revision,
                  builder: (_, _) => _hasLetters
                      ? LetterRail(selected: _query.startsWith, focusNode: _letterNode, onSelect: _onLetter)
                      : const SizedBox(),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _bar() {
    final hasTitles = _hasTitles.value;
    return Row(
      // The number of items stays beside the name when the buttons go below it.
      crossAxisAlignment: widget.title == null ? CrossAxisAlignment.center : CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: 26,
      children: [
        Expanded(
          child: OverflowBar(
            spacing: 26,
            overflowSpacing: 12,
            children: [
              if (widget.title case final String title)
                Text(title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 26,
                children: [
                  Flexible(
                    flex: hasTitles ? 1 : 0,
                    child: ButtonRow(focusNode: _barNode, actions: _tools()),
                  ),
                  if (!hasTitles) Expanded(child: _highlightedName()),
                ],
              ),
            ],
          ),
        ),
        Text(_status, style: TextStyles.small),
        if (widget.title != null) const CornerSpace.besideTitle(),
      ],
    );
  }

  List<RowAction> _tools() {
    final filters = _query.choices.count;
    return [
      if (_query.sorts.length > 1)
        RowAction(
          label: '${t('sort')}: ${t('sort_${keyOf(_query.sort)}')}',
          icon: _query.sort == ItemSort.random
              ? AppIcons.sort
              : (_isAscending ? AppIcons.ascending : AppIcons.descending),
          onSelect: () => unawaited(_chooseSort()),
        ),
      if (_query.filterGroups.isNotEmpty)
        RowAction(
          label: filters == 0 ? t('filter') : t('filter_count', {'count': filters}),
          icon: AppIcons.filter,
          isOn: filters > 0,
          onSelect: () => unawaited(_chooseFilters()),
        ),
      RowAction(label: t('view'), icon: AppIcons.look, isIconOnly: true, onSelect: () => unawaited(_chooseLook())),
      if (_canPlay) ...[
        RowAction(
          label: t('play_all'),
          icon: AppIcons.play,
          isIconOnly: true,
          onSelect: () => unawaited(_play(isShuffled: false)),
        ),
        RowAction(
          label: t('shuffle'),
          icon: AppIcons.shuffle,
          isIconOnly: true,
          onSelect: () => unawaited(_play(isShuffled: true)),
        ),
      ],
      if (_query.canSurprise && (_items.total ?? 0) > 1)
        RowAction(
          label: t('surprise_me'),
          icon: AppIcons.surprise,
          isIconOnly: true,
          onSelect: () => unawaited(_surprise()),
        ),
      if (widget.onSearch case final VoidCallback onSearch)
        RowAction(label: t('search'), icon: AppIcons.search, isIconOnly: true, onSelect: onSearch),
    ];
  }

  /// Without titles under the cards, the one the remote is on is named here.
  Widget _highlightedName() => ValueListenableBuilder(
    valueListenable: _highlighted,
    builder: (_, item, _) {
      final caption = captionAnywhere(item ?? const BaseItemDto({}));
      return Text(
        [caption.title, ?caption.detail].join(' · '),
        style: TextStyles.label,
        textAlign: TextAlign.end,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    },
  );

  String get _status {
    final total = _items.total ?? 0;
    // Where there is nothing at all, the grid says why.
    if (_playFailure ?? (total == 0 ? null : _items.failure) case final Exception failure) {
      return describeError(failure);
    }

    return total == 0 ? '' : plural('items', total);
  }
}
