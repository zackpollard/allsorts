import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'item_card.dart';

/// A grid of posters that loads as you go, as one stop for the remote.
class ItemGrid extends StatefulWidget {
  const ItemGrid({
    super.key,
    required this.items,
    required this.onSelect,
    this.focusNode,
    this.isAutofocused = false,
    this.columns = 7,
    this.padding = const EdgeInsets.symmetric(horizontal: Sizes.gutter),
    this.onLeave,
  });

  final PagedList<BaseItemDto> items;
  final ValueChanged<BaseItemDto> onSelect;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final int columns;
  final EdgeInsets padding;

  /// Called when left is pressed in the first column. Returns whether focus moved.
  final bool Function()? onLeave;

  @override
  State<ItemGrid> createState() => _ItemGridState();
}

class _ItemGridState extends State<ItemGrid> {
  /// Focused cards grow past the edge of the first row.
  static const _topSpace = 10.0;
  static const _rowGap = 16.0;

  final _scroll = ScrollController();
  int _index = 0;
  bool _hasFocus = false;

  int get _total => widget.items.total ?? 0;

  double get _rowExtent => CardShape.poster.heightWithLabel + _rowGap;

  @override
  void didUpdateWidget(ItemGrid old) {
    super.didUpdateWidget(old);
    _index = _index.clamp(0, _total == 0 ? 0 : _total - 1);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    final column = _index % widget.columns;
    switch (press.key) {
      case RemoteKey.left when column > 0:
        _highlight(_index - 1);
      case RemoteKey.left:
        return widget.onLeave?.call() ?? true;
      case RemoteKey.right when column < widget.columns - 1 && _index < _total - 1:
        _highlight(_index + 1);
      case RemoteKey.right:
        break;
      case RemoteKey.up when _index >= widget.columns:
        _highlight(_index - widget.columns);
      case RemoteKey.down when _index ~/ widget.columns < (_total - 1) ~/ widget.columns:
        // The last row may be shorter.
        _highlight((_index + widget.columns).clamp(0, _total - 1));
      case RemoteKey.down:
        break;
      case RemoteKey.select:
        final item = widget.items[_index];
        if (item != null && !press.isRepeat) {
          widget.onSelect(item);
        }
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index) {
    setState(() => _index = index);
    unawaited(widget.items.retry(index));
    final top = index ~/ widget.columns * _rowExtent;
    _scroll.animateTo(
      top.clamp(0, _scroll.position.maxScrollExtent),
      duration: scrollDuration,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: GridView.builder(
      controller: _scroll,
      padding: widget.padding.add(const EdgeInsets.only(top: _topSpace, bottom: 40)),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: widget.columns,
        mainAxisExtent: CardShape.poster.heightWithLabel,
        mainAxisSpacing: _rowGap,
        crossAxisSpacing: Sizes.cardGap,
      ),
      itemCount: _total,
      itemBuilder: (context, index) {
        unawaited(widget.items.ensure(index));
        final item = widget.items[index];
        return Align(
          alignment: Alignment.topLeft,
          child: item == null
              ? const _EmptyCard()
              : GestureDetector(
                  onTap: () {
                    _highlight(index);
                    widget.onSelect(item);
                  },
                  child: ItemCard(item: item, shape: CardShape.poster, isFocused: _hasFocus && index == _index),
                ),
        );
      },
    ),
  );
}

/// Holds the place of a card whose page is still loading.
class _EmptyCard extends StatelessWidget {
  const _EmptyCard();

  @override
  Widget build(BuildContext context) => Container(
    width: CardShape.poster.size.width,
    height: CardShape.poster.size.height,
    decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
  );
}
