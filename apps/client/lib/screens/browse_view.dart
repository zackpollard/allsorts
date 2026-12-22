import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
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

/// Everything in one library or folder.
class BrowseView extends StatefulWidget {
  const BrowseView({super.key, required this.parent, this.focusNode, this.title});

  final BaseItemDto parent;

  /// Where focus goes when coming from the navigation above.
  final FocusNode? focusNode;

  /// Shown when this is a screen of its own.
  final String? title;

  @override
  State<BrowseView> createState() => _BrowseViewState();
}

class _BrowseViewState extends State<BrowseView> {
  late final Library _library = SessionScope.of(context).library;
  final _ownGridNode = FocusNode();
  final _filterNode = FocusNode();
  LibrarySort _sort = LibrarySort.name;
  bool _isUnwatchedOnly = false;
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

  PagedList<BaseItemDto> _load() {
    final items = _library.browse(widget.parent, sort: _sort, isUnwatchedOnly: _isUnwatchedOnly);
    _stopItems = items.revision.listen((_) => setState(() {}));
    unawaited(items.ensure(0));
    return items;
  }

  void _reload() {
    _stopItems();
    _items = _load();
  }

  Future<void> _chooseSort() async {
    final choice = await showOptions(
      context,
      title: t('sort'),
      selected: _sort,
      options: [for (final sort in LibrarySort.values) Option(value: sort, label: t('sort_${sort.name}'))],
    );
    if (choice != null && mounted) {
      setState(() {
        _sort = choice.value;
        _reload();
      });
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
        SizedBox(height: widget.title == null ? 92 : 40),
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
                    label: '${t('sort')}: ${t('sort_${_sort.name}')}',
                    onSelect: () => unawaited(_chooseSort()),
                  ),
                  RowAction(
                    label: '${t('unwatched_only')}: ${t(_isUnwatchedOnly ? 'on' : 'off')}',
                    isOn: _isUnwatchedOnly,
                    onSelect: () => setState(() {
                      _isUnwatchedOnly = !_isUnwatchedOnly;
                      _reload();
                    }),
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
      key: ValueKey((_sort, _isUnwatchedOnly)),
      items: _items,
      focusNode: _gridNode,
      isAutofocused: true,
      onSelect: (item) => openItem(context, item),
      onHold: (item) => unawaited(showItemMenu(context, item)),
    );
  }
}
