import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/item_card.dart';
import '../components/item_grid.dart';
import '../components/load_view.dart';
import '../components/option_menu.dart';
import '../components/spinner.dart';
import '../i18n.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'item_menu.dart';
import 'open_item.dart';

/// A long list of items as a grid, with its orders and filters above.
class ItemListView extends StatefulWidget {
  const ItemListView({
    super.key,
    required this.query,
    this.shape = CardShape.poster,
    this.focusNode,
    this.title,
    this.top = Sizes.topBar,
  });

  /// Where the list starts. The viewer can change its order and filters.
  final ItemQuery query;
  final CardShape shape;

  /// Where focus goes when coming from the navigation above.
  final FocusNode? focusNode;

  /// Shown when this is a screen of its own.
  final String? title;

  /// Room for whatever is above.
  final double top;

  @override
  State<ItemListView> createState() => _ItemListViewState();
}

class _ItemListViewState extends State<ItemListView> {
  late final Library _library = SessionScope.of(context).library;
  final _ownGridNode = FocusNode();
  final _filterNode = FocusNode();
  late ItemQuery _query = widget.query;
  late PagedList<BaseItemDto> _items;
  late void Function() _stopItems;
  late final void Function() _stopLibrary;

  FocusNode get _gridNode => widget.focusNode ?? _ownGridNode;

  @override
  void initState() {
    super.initState();
    _stopLibrary = _library.revision.listen((_) => setState(_reload));
    _items = _load();
  }

  @override
  void dispose() {
    _stopItems();
    _stopLibrary();
    _ownGridNode.dispose();
    _filterNode.dispose();
    super.dispose();
  }

  bool get _isUnwatchedOnly => _query.filters.contains(ItemFilter.isUnplayed);

  PagedList<BaseItemDto> _load() {
    final items = _library.list(_query);
    _stopItems = items.revision.listen((_) => setState(() {}));
    unawaited(items.ensure(0));
    return items;
  }

  void _reload() {
    _stopItems();
    _items = _load();
  }

  void _change(ItemQuery query) => setState(() {
    _query = query;
    _reload();
  });

  Future<void> _chooseSort() async {
    final choice = await showOptions(
      context,
      title: t('sort'),
      selected: _query.sort,
      options: [for (final sort in ItemSort.values) Option(value: sort, label: t('sort_${sort.name}'))],
    );
    if (choice != null && mounted) {
      _change(_query.copyWith(sort: choice.value));
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _gridNode.hasFocus:
        _filterNode.requestFocus();
      case RemoteKey.down when _filterNode.hasFocus:
        _gridNode.requestFocus();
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
        SizedBox(height: widget.top),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sizes.gutter),
          child: Row(
            spacing: 26,
            children: [
              if (widget.title case final String title) Text(title, style: TextStyles.title),
              ButtonRow(
                focusNode: _filterNode,
                actions: [
                  RowAction(
                    label: '${t('sort')}: ${t('sort_${_query.sort.name}')}',
                    onSelect: () => unawaited(_chooseSort()),
                  ),
                  RowAction(
                    label: '${t('unwatched_only')}: ${t(_isUnwatchedOnly ? 'on' : 'off')}',
                    isOn: _isUnwatchedOnly,
                    onSelect: () =>
                        _change(_query.copyWith(filters: _isUnwatchedOnly ? const {} : const {ItemFilter.isUnplayed})),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(child: _content()),
      ],
    ),
  );

  Widget _content() {
    final total = _items.total;
    if (total == null && _items.failure != null) {
      return ErrorPanel(
        message: describeError(_items.failure!),
        focusNode: _gridNode,
        onRetry: () => unawaited(_items.retry(0)),
      );
    }

    if (total == null) {
      return const Center(child: Spinner());
    }

    if (total == 0) {
      return Center(child: Text(t('library_empty'), style: TextStyles.heading));
    }

    return ItemGrid(
      key: ValueKey(_query),
      items: _items,
      shape: widget.shape,
      focusNode: _gridNode,
      isAutofocused: true,
      onSelect: (item) => openItem(context, item),
      onHold: (item) => unawaited(showItemMenu(context, item)),
    );
  }
}
