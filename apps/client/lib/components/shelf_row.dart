import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../theme.dart';
import 'card_row.dart';
import 'item_card.dart';

/// A titled row of cards.
class ShelfRow extends StatefulWidget {
  const ShelfRow({
    super.key,
    required this.title,
    required this.items,
    required this.shape,
    required this.onSelect,
    this.onHold,
    this.onHighlight,
    this.focusNode,
    this.isAutofocused = false,
    this.initialIndex = 0,
    this.caption = captionAnywhere,
    this.artwork,
  });

  static const _bottomSpace = 14.0;

  static double heightFor(CardShape shape) => ShelfTitle.height + shape.heightWithLabel + _bottomSpace;

  final String title;
  final List<BaseItemDto> items;
  final CardShape shape;
  final ValueChanged<BaseItemDto> onSelect;
  final ValueChanged<BaseItemDto>? onHold;
  final ValueChanged<BaseItemDto>? onHighlight;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final int initialIndex;
  final Captioner caption;
  final ArtworkPicker? artwork;

  @override
  State<ShelfRow> createState() => _ShelfRowState();
}

class _ShelfRowState extends State<ShelfRow> {
  bool _hasFocus = false;

  ValueChanged<int>? _onItem(ValueChanged<BaseItemDto>? onItem) =>
      onItem == null ? null : (index) => onItem(widget.items[index]);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ShelfTitle(widget.title, isActive: _hasFocus),
      CardRow(
        count: widget.items.length,
        extent: widget.shape.size.width + Sizes.cardGap,
        height: widget.shape.heightWithLabel,
        focusNode: widget.focusNode,
        isAutofocused: widget.isAutofocused,
        initialIndex: widget.initialIndex,
        onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
        onSelect: (index) => widget.onSelect(widget.items[index]),
        onHold: _onItem(widget.onHold),
        onHighlight: _onItem(widget.onHighlight),
        builder: (context, index, {required isFocused}) => ItemCard(
          item: widget.items[index],
          shape: widget.shape,
          isFocused: isFocused,
          caption: widget.caption,
          artwork: widget.artwork,
        ),
      ),
    ],
  );
}

class ShelfTitle extends StatelessWidget {
  const ShelfTitle(this.title, {super.key, required this.isActive});

  static const height = 40.0;

  final String title;

  /// Whether the remote is in the row below.
  final bool isActive;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    padding: const EdgeInsetsDirectional.only(start: Sizes.gutter),
    child: Text(title, style: TextStyles.heading.copyWith(color: isActive ? Palette.text : Palette.textMuted)),
  );
}
