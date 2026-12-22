import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'item_card.dart';

/// A titled row of cards that keeps its place when you leave and come back.
class ShelfRow extends StatefulWidget {
  const ShelfRow({
    super.key,
    required this.title,
    required this.items,
    required this.shape,
    required this.onSelect,
    this.onHighlight,
    this.focusNode,
    this.isAutofocused = false,
    this.initialIndex = 0,
    this.caption = captionAnywhere,
  });

  static const _titleHeight = 40.0;
  static const _bottomSpace = 14.0;

  static double heightFor(CardShape shape) => _titleHeight + shape.heightWithLabel + _bottomSpace;

  final String title;
  final List<BaseItemDto> items;
  final CardShape shape;
  final ValueChanged<BaseItemDto> onSelect;
  final ValueChanged<BaseItemDto>? onHighlight;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final int initialIndex;
  final Captioner caption;

  @override
  State<ShelfRow> createState() => _ShelfRowState();
}

class _ShelfRowState extends State<ShelfRow> {
  late int _index = widget.initialIndex;
  late final _scroll = ScrollController(initialScrollOffset: widget.initialIndex * _extent);
  bool _hasFocus = false;

  double get _extent => widget.shape.size.width + Sizes.cardGap;

  @override
  void didUpdateWidget(ShelfRow old) {
    super.didUpdateWidget(old);
    // Items leave the shelf once watched, so the highlighted one may be gone.
    if (_index >= widget.items.length) {
      _index = widget.items.isEmpty ? 0 : widget.items.length - 1;
    }
    if (_hasFocus && old.items != widget.items) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when _index > 0:
        _highlight(_index - 1);
      case RemoteKey.right when _index < widget.items.length - 1:
        _highlight(_index + 1);
      case RemoteKey.left || RemoteKey.right:
        break;
      case RemoteKey.select when widget.items.isNotEmpty:
        if (!press.isRepeat) {
          widget.onSelect(widget.items[_index]);
        }
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index) {
    setState(() => _index = index);
    _scroll.animateTo(
      (index * _extent).clamp(0, _scroll.position.maxScrollExtent),
      duration: scrollDuration,
      curve: Curves.easeOutCubic,
    );
    _announce();
  }

  void _announce() {
    if (mounted && widget.items.isNotEmpty) {
      widget.onHighlight?.call(widget.items[_index]);
    }
  }

  void _onFocusChange(bool hasFocus) {
    setState(() => _hasFocus = hasFocus);
    if (hasFocus) {
      _announce();
    }
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onFocusChange: _onFocusChange,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: ShelfRow._titleHeight,
          padding: const EdgeInsets.only(left: Sizes.gutter),
          child: Text(
            widget.title,
            style: TextStyles.heading.copyWith(color: _hasFocus ? Palette.text : Palette.textMuted),
          ),
        ),
        SizedBox(
          height: widget.shape.heightWithLabel,
          child: ListView.builder(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            // Focused cards grow past the edge of the row.
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(horizontal: Sizes.gutter),
            itemExtent: _extent,
            itemCount: widget.items.length,
            itemBuilder: (context, index) => Align(
              alignment: Alignment.topLeft,
              child: GestureDetector(
                onTap: () {
                  _highlight(index);
                  widget.onSelect(widget.items[index]);
                },
                child: ItemCard(
                  item: widget.items[index],
                  shape: widget.shape,
                  isFocused: _hasFocus && index == _index,
                  caption: widget.caption,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
