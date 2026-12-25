import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../dev/timing.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../theme.dart';
import 'card_row.dart';
import 'focus_frame.dart';
import 'item_card.dart';
import 'picture_card.dart';
import 'pressable.dart';
import 'room.dart';
import 'room_text.dart';
import 'spoken_heading.dart';

/// Where a row offers the whole list it is the start of.
enum ShowAll { first, last }

/// A titled row of items.
class ShelfRow extends StatelessWidget {
  const ShelfRow({
    super.key,
    required this.title,
    required this.items,
    required this.shape,
    required this.onSelect,
    this.onHold,
    this.onPlay,
    this.playerOf,
    this.onHighlight,
    this.focusNode,
    this.isAutofocused = false,
    this.initialIndex = 0,
    this.restartOn,
    this.heirOf,
    this.caption = captionAnywhere,
    this.artwork,
    this.isCountingNew = false,
    this.onShowAll,
    this.onHoldAll,
    this.showAll = ShowAll.last,
    this.failure,
    this.onRetry,
  });

  /// Places held open while the items are still loading.
  static const _placeholders = 8;

  /// Stands for the card that shows all, see [CardRow.idOf].
  static const _allId = 'all';

  static double heightFor(BuildContext context, CardShape shape) =>
      CardShelf.heightFor(context, shape.sizeIn(Room.of(context)));

  final String title;

  /// Null while loading, and when that failed.
  final List<BaseItemDto>? items;
  final CardShape shape;
  final ValueChanged<BaseItemDto> onSelect;
  final ValueChanged<BaseItemDto>? onHold;

  /// For the play key. Returns whether it was used.
  final bool Function(BaseItemDto item)? onPlay;

  /// What plays when the picture on a card is pressed. Null for one where that does the same as the rest of it.
  final VoidCallback? Function(BaseItemDto item)? playerOf;
  final ValueChanged<BaseItemDto>? onHighlight;
  final FocusNode? focusNode;
  final bool isAutofocused;

  /// See [CardRow.initialIndex].
  final int initialIndex;

  /// See [CardRow.restartOn].
  final Object? restartOn;

  /// See [CardRow.heirOf].
  final Object? Function(Object id)? heirOf;
  final Captioner caption;
  final ArtworkPicker? artwork;

  /// See [ItemCard.isCountingNew].
  final bool isCountingNew;

  /// Adds a card that opens the whole list.
  final VoidCallback? onShowAll;

  /// For when select is held down on that card.
  final VoidCallback? onHoldAll;
  final ShowAll showAll;

  /// Why there are no items.
  final String? failure;

  /// What select does while there are none.
  final VoidCallback? onRetry;

  bool get _isAllFirst => onShowAll != null && showAll == ShowAll.first;

  int get _count => (items?.length ?? _placeholders) + (onShowAll == null || items == null ? 0 : 1);

  /// Null for the card that shows all, and for places held open.
  BaseItemDto? _itemAt(int index) {
    final position = _isAllFirst ? index - 1 : index;
    return position < 0 ? null : items?.elementAtOrNull(position);
  }

  void _onSelect(int index) {
    if (items == null) {
      return onRetry?.call();
    }

    final item = _itemAt(index);
    item == null ? onShowAll?.call() : onSelect(item);
  }

  ValueChanged<int>? _onItem(ValueChanged<BaseItemDto>? onItem, {VoidCallback? onAll}) => onItem == null
      ? null
      : (index) {
          if (_itemAt(index) case final BaseItemDto item) {
            onItem(item);
          } else if (items != null) {
            onAll?.call();
          }
        };

  bool _onPlay(int index) => switch (_itemAt(index)) {
    final BaseItemDto item => onPlay?.call(item) ?? false,
    null => false,
  };

  @override
  Widget build(BuildContext context) => CardShelf(
    title: title,
    onTitle: Hands.canTouch(context) ? onShowAll : null,
    note: failure,
    count: _count,
    size: shape.sizeIn(Room.of(context)),
    focusNode: focusNode,
    isAutofocused: isAutofocused,
    initialIndex: initialIndex,
    restartOn: restartOn,
    idOf: (index) => items == null ? null : _itemAt(index)?.id ?? _allId,
    heirOf: heirOf,
    onSelect: _onSelect,
    onHold: _onItem(onHold, onAll: onHoldAll),
    onPlay: _onPlay,
    onHighlight: _onItem(onHighlight),
    builder: _card,
  );

  Widget _card(BuildContext context, int index, {required bool isFocused}) {
    final size = shape.sizeIn(Room.of(context));
    if (items == null) {
      return EmptyCard(shape: shape, size: size, isFocused: isFocused);
    }

    markCards(items!);
    final item = _itemAt(index);
    return item == null
        ? _AllCard(size: size, isFocused: isFocused)
        : ItemCard(
            item: item,
            shape: shape,
            size: size,
            isFocused: isFocused,
            caption: caption,
            artwork: artwork,
            onPlay: playerOf?.call(item),
            isCountingNew: isCountingNew,
          );
  }
}

/// A titled row of cards of any kind.
class CardShelf extends StatefulWidget {
  const CardShelf({
    super.key,
    required this.title,
    required this.count,
    required this.size,
    required this.builder,
    required this.onSelect,
    this.onTitle,
    this.onHold,
    this.onPlay,
    this.onHighlight,
    this.idOf,
    this.heirOf,
    this.note,
    this.focusNode,
    this.isAutofocused = false,
    this.initialIndex = 0,
    this.restartOn,
  });

  static const _bottomSpace = 14.0;

  static double heightFor(BuildContext context, Size size) =>
      ShelfTitle.heightOf(context) + size.height + PictureCard.labelHeightOf(context) + _bottomSpace;

  final String title;

  /// See [ShelfTitle.onOpen].
  final VoidCallback? onTitle;

  /// See [ShelfTitle.note].
  final String? note;
  final int count;

  /// Of the picture on each card.
  final Size size;
  final Widget Function(BuildContext context, int index, {required bool isFocused}) builder;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onHold;
  final bool Function(int index)? onPlay;
  final ValueChanged<int>? onHighlight;

  /// See [CardRow.idOf].
  final Object? Function(int index)? idOf;

  /// See [CardRow.heirOf].
  final Object? Function(Object id)? heirOf;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final int initialIndex;
  final Object? restartOn;

  @override
  State<CardShelf> createState() => _CardShelfState();
}

class _CardShelfState extends State<CardShelf> {
  bool _hasFocus = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ShelfTitle(widget.title, note: widget.note, isActive: _hasFocus, onOpen: widget.onTitle),
      CardRow(
        count: widget.count,
        extent: widget.size.width + Room.of(context).cardGap,
        height: widget.size.height + PictureCard.labelHeightOf(context),
        focusNode: widget.focusNode,
        isAutofocused: widget.isAutofocused,
        initialIndex: widget.initialIndex,
        restartOn: widget.restartOn,
        idOf: widget.idOf,
        heirOf: widget.heirOf,
        onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
        onSelect: widget.onSelect,
        onHold: widget.onHold,
        onPlay: widget.onPlay,
        onHighlight: widget.onHighlight,
        builder: widget.builder,
      ),
    ],
  );
}

/// Opens the whole list a row is the start of.
class _AllCard extends StatelessWidget {
  const _AllCard({required this.size, required this.isFocused});

  final Size size;
  final bool isFocused;

  @override
  Widget build(BuildContext context) {
    final color = isFocused || Hands.areFingers(context) ? Palette.text : Palette.textMuted;
    return Semantics(
      button: true,
      child: FocusFrame(
        isFocused: isFocused,
        child: Container(
          width: size.width,
          height: size.height,
          decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 10,
            children: [
              Icon(AppIcons.look, size: 34, color: color),
              Text(t('show_all'), style: TextStyles.label.copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

class ShelfTitle extends StatelessWidget {
  const ShelfTitle(this.title, {super.key, this.note, required this.isActive, this.onOpen});

  static double heightOf(BuildContext context) => 40 * RoomText.growthOf(context);

  final String title;

  /// What is wrong with the row.
  final String? note;

  /// Whether the remote is in the row below.
  final bool isActive;

  /// Leads to everything of its kind, for whom the end of the row is far away.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) => Container(
    height: heightOf(context),
    padding: Room.marginsOf(context),
    child: SpokenHeading(child: onOpen == null ? _buildWords(context) : _buildButton(context)),
  );

  Widget _buildWords(BuildContext context) => Text.rich(
    TextSpan(
      text: title,
      children: [if (note case final String note) TextSpan(text: '   $note', style: TextStyles.small)],
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyles.heading.copyWith(color: isActive || Hands.areFingers(context) ? Palette.text : Palette.textMuted),
  );

  Widget _buildButton(BuildContext context) => Align(
    alignment: AlignmentDirectional.topStart,
    child: Semantics(
      container: true,
      button: true,
      child: Pressable(
        onPress: onOpen,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            Flexible(child: _buildWords(context)),
            const Icon(AppIcons.chevron, size: 24, color: Palette.textMuted),
          ],
        ),
      ),
    ),
  );
}
