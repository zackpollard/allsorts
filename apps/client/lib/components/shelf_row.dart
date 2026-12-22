import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../i18n.dart';
import '../icons.dart';
import '../theme.dart';
import 'card_row.dart';
import 'focus_frame.dart';
import 'item_card.dart';

/// Where a row offers the whole list it is the start of.
enum ShowAll { first, last }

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
    this.isCountingNew = false,
    this.onShowAll,
    this.showAll = ShowAll.last,
  });

  static const _bottomSpace = 14.0;

  /// Places held open while the items are still loading.
  static const _placeholders = 8;

  static double heightFor(CardShape shape) => ShelfTitle.height + shape.heightWithLabel + _bottomSpace;

  final String title;

  /// Null while loading.
  final List<BaseItemDto>? items;
  final CardShape shape;
  final ValueChanged<BaseItemDto> onSelect;
  final ValueChanged<BaseItemDto>? onHold;
  final ValueChanged<BaseItemDto>? onHighlight;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final int initialIndex;
  final Captioner caption;
  final ArtworkPicker? artwork;

  /// See [ItemCard.isCountingNew].
  final bool isCountingNew;

  /// Adds a card that opens the whole list.
  final VoidCallback? onShowAll;
  final ShowAll showAll;

  @override
  State<ShelfRow> createState() => _ShelfRowState();
}

class _ShelfRowState extends State<ShelfRow> {
  bool _hasFocus = false;

  List<BaseItemDto> get _items => widget.items ?? const [];

  bool get _isAllFirst => widget.onShowAll != null && widget.showAll == ShowAll.first;

  int get _count => _items.length + (widget.onShowAll == null ? 0 : 1);

  /// Null for the card that shows all.
  BaseItemDto? _itemAt(int index) {
    final position = _isAllFirst ? index - 1 : index;
    return position < 0 ? null : _items.elementAtOrNull(position);
  }

  void _onSelect(int index) {
    if (widget.items == null) {
      return;
    }

    final item = _itemAt(index);
    item == null ? widget.onShowAll?.call() : widget.onSelect(item);
  }

  ValueChanged<int>? _onItem(ValueChanged<BaseItemDto>? onItem) => onItem == null
      ? null
      : (index) {
          if (_itemAt(index) case final BaseItemDto item) {
            onItem(item);
          }
        };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ShelfTitle(widget.title, isActive: _hasFocus),
      CardRow(
        count: widget.items == null ? ShelfRow._placeholders : _count,
        extent: widget.shape.size.width + Sizes.cardGap,
        height: widget.shape.heightWithLabel,
        focusNode: widget.focusNode,
        isAutofocused: widget.isAutofocused,
        initialIndex: widget.initialIndex,
        idOf: (index) => _itemAt(index)?.id,
        onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
        onSelect: _onSelect,
        onHold: _onItem(widget.onHold),
        onHighlight: _onItem(widget.onHighlight),
        builder: _card,
      ),
    ],
  );

  Widget _card(BuildContext context, int index, {required bool isFocused}) {
    if (widget.items == null) {
      return EmptyCard(shape: widget.shape, isFocused: isFocused);
    }

    final item = _itemAt(index);
    return item == null
        ? _AllCard(shape: widget.shape, isFocused: isFocused)
        : ItemCard(
            item: item,
            shape: widget.shape,
            isFocused: isFocused,
            caption: widget.caption,
            artwork: widget.artwork,
            isCountingNew: widget.isCountingNew,
          );
  }
}

/// Opens the whole list a row is the start of.
class _AllCard extends StatelessWidget {
  const _AllCard({required this.shape, required this.isFocused});

  final CardShape shape;
  final bool isFocused;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: FocusFrame(
      isFocused: isFocused,
      child: Container(
        width: shape.size.width,
        height: shape.size.height,
        decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 10,
          children: [
            Icon(AppIcons.look, size: 34, color: isFocused ? Palette.text : Palette.textMuted),
            Text(t('show_all'), style: TextStyles.label.copyWith(color: isFocused ? Palette.text : Palette.textMuted)),
          ],
        ),
      ),
    ),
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
    padding: const EdgeInsets.symmetric(horizontal: Sizes.gutter),
    child: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyles.heading.copyWith(color: isActive ? Palette.text : Palette.textMuted),
    ),
  );
}
