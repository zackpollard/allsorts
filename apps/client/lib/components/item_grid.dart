import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../dev/timing.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import 'button_row.dart';
import 'edges.dart';
import 'highlight_scroll.dart';
import 'item_card.dart';
import 'kept_page.dart';
import 'load_view.dart';
import 'measured.dart';
import 'message_panel.dart';
import 'observe.dart';
import 'picture_card.dart';
import 'pressable.dart';
import 'room.dart';
import 'spinner.dart';

/// A grid of cards that loads as you go, as one stop for the remote.
class ItemGrid extends StatefulWidget {
  const ItemGrid({
    super.key,
    required this.items,
    required this.onSelect,
    this.onHold,
    this.onPlay,
    this.focusNode,
    this.isAutofocused = false,
    this.shape = CardShape.poster,
    this.hasTitles = true,
    this.caption = captionAnywhere,
    this.emptyMessage,
    this.emptyAction,
    this.onHighlight,
    this.onPlace,
    this.head,
    this.chosen,
  });

  final PagedList<BaseItemDto> items;
  final ValueChanged<BaseItemDto> onSelect;
  final ValueChanged<BaseItemDto>? onHold;

  /// For the play key. Returns whether it was used.
  final bool Function(BaseItemDto item)? onPlay;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final CardShape shape;
  final bool hasTitles;
  final Captioner caption;

  /// Shown when the list turns out to be empty.
  final String? emptyMessage;

  /// Something to do about that, for select.
  final RowAction? emptyAction;
  final ValueChanged<BaseItemDto>? onHighlight;

  /// Told where the list is: at the title that someone went to, and otherwise at what the first row in sight ends with.
  final ValueChanged<BaseItemDto>? onPlace;

  /// Stands above the cards and scrolls away with them. The remote gets there through whoever shows it.
  final Widget? head;

  /// Those that are marked while someone chooses several. What a press does then is up to whoever shows the grid.
  final ChosenTitles? chosen;

  /// How much room [count] cards with titles take.
  static double heightFor(BuildContext context, {required int count, required CardShape shape}) {
    final (:columns, :card) = shape.gridOn(context);
    final rows = (count + columns - 1) ~/ columns;
    return ItemGridState._top +
        ItemGridState._bottom +
        rows * (card.height + PictureCard.labelHeightOf(context) + ItemGridState._rowGap);
  }

  @override
  State<ItemGrid> createState() => ItemGridState();
}

class ItemGridState extends State<ItemGrid> {
  /// Focused cards grow past the edge of the first row.
  static const _top = 10.0;
  static const _bottom = 40.0;
  static const _rowGap = 16.0;

  /// Rows moved by at once with the channel keys, about what a screen shows.
  static const _pageRows = 2;

  late final _scroll = HighlightScroll(
    (_) => _isAtHead ? 0 : _offsetOf(_index ~/ _columns),
    extentOf: () => _rowExtent,
    onHand: Hands.follow(context, _stayInSight),
  );
  late void Function() _stop;
  Key _listKey = UniqueKey();
  int _index = 0;
  int _columns = 1;
  Size _card = Size.zero;
  double _labelHeight = 0;
  final _headNode = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _headKey = GlobalKey();

  /// Of what stands above the cards, once that was laid out.
  double _headHeight = 0;

  /// Whether keys brought that into sight, away from the highlight.
  bool _isAtHead = false;

  /// Whether someone went to the highlighted item with [goTo], and nobody moved on since. Near its end, the list does not
  /// go as far as to begin with that.
  bool _isAtGoal = false;

  /// The highlighted item, to find it again when the list changes around it.
  String? _id;
  bool _hasFocus = false;

  /// Counts what moved the highlight, so that a place that was found too late is left alone.
  int _moves = 0;

  int get _total => widget.items.total ?? 0;

  double get _cardExtent => _card.height + (widget.hasTitles ? _labelHeight : 0);

  double get _rowExtent => _cardExtent + _rowGap;

  /// How far down the first row begins. The head goes away where there is more room, and when a finger gives way to keys.
  double get _firstRow => widget.head == null ? 0 : _headHeight;

  /// What stands above the first row is in sight with that.
  double _offsetOf(int row) => row == 0 ? 0 : _firstRow + row * _rowExtent;

  @override
  void initState() {
    super.initState();
    _listen();
    _scroll.addListener(_tellPlace);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll.lower = WithinEdges.lowerOf(context);
    _arrange();
  }

  /// The highlight stays on its card while the rows get other cards.
  void _arrange() {
    final (:columns, :card) = widget.shape.gridOn(context);
    _card = card;
    _labelHeight = PictureCard.labelHeightOf(context);
    if (columns != _columns) {
      _columns = columns;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scroll.reveal(duration: Duration.zero));
    }
  }

  @override
  void didUpdateWidget(ItemGrid old) {
    super.didUpdateWidget(old);
    _arrange();
    if (old.items != widget.items) {
      _moves++;
      _stop();
      // One that has loaded is a new version of what was here. Any other starts at its top.
      if (widget.items.total == null) {
        _index = 0;
        _id = null;
        _isAtGoal = false;
        _listKey = UniqueKey();
      }
      _listen();
    }
    _follow();
  }

  @override
  void dispose() {
    _stop();
    _headNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _listen() {
    _stop = widget.items.revision.listen((_) => KeptPage.whenShown(context, _onItems));
    unawaited(widget.items.ensure(_index));
  }

  void _onItems() {
    setState(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _tellPlace() : null);
    // A list without cards has nothing else that would ask.
    unawaited(widget.items.ensure(_index));
  }

  /// Keeps the highlight on the same item when others come or go around it.
  void _follow() {
    _index = _index.clamp(0, _total == 0 ? 0 : _total - 1);
    final here = widget.items[_index];
    if (here == null) {
      return;
    }

    final moved = _id == null || here.id == _id ? null : widget.items.find((item) => item.id == _id, near: _index);
    if (moved != null) {
      final isOtherRow = moved ~/ _columns != _index ~/ _columns;
      _index = moved;
      if (isOtherRow) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scroll.reveal(duration: Duration.zero));
      }
    }
    if (_id != widget.items[_index]?.id) {
      _id = widget.items[_index]?.id;
      WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
    }
  }

  /// Once the cards there have come as well, because a list can be scrolled to where it has none yet.
  void _tellPlace() {
    if (widget.onPlace == null || !_scroll.hasClients || !_scroll.position.hasPixels) {
      return;
    }

    final row = max(0, ((_scroll.offset - _firstRow) / _rowExtent).round());
    final item = widget.items[_isAtGoal ? _index : min((row + 1) * _columns, _total) - 1];
    if (item != null) {
      widget.onPlace!(item);
    }
  }

  /// From when the remote is here on, the highlight stays on its item whatever comes before it.
  void _onFocusChange(bool hasFocus) {
    setState(() {
      _hasFocus = hasFocus;
      if (hasFocus) {
        _follow();
      }
    });
    if (hasFocus && _isAtHead) {
      _isAtHead = false;
      _scroll.reveal(duration: Duration.zero);
    }
  }

  /// From the letters it can be far away. A finger or a mouse only gets to what is in sight.
  void _onHeadFocus(bool hasFocus) {
    if (hasFocus && Hands.of(context)?.inUse.value == Hand.keys) {
      _isAtHead = true;
      _scroll.reveal(duration: Duration.zero);
    }
  }

  void _announce() {
    if (widget.items[_index] case final BaseItemDto item when mounted) {
      widget.onHighlight?.call(item);
    }
  }

  void _onHold() {
    if (widget.items[_index] case final BaseItemDto item) {
      widget.onHold!(item);
    }
  }

  /// What select does while there are no cards.
  VoidCallback? get _remedy {
    if (_total > 0) {
      return null;
    }

    return widget.items.failure == null ? widget.emptyAction?.onSelect : () => unawaited(widget.items.retry(0));
  }

  bool _onPress(RemotePress press) {
    if (_total == 0) {
      if (press.key == RemoteKey.select && !press.isRepeat) {
        _remedy?.call();
      }
      return press.key == RemoteKey.select;
    }

    final column = _index % _columns;
    switch (press.key) {
      case RemoteKey.left when column > 0:
        _highlight(_index - 1);
      case RemoteKey.left:
        break;
      case RemoteKey.right when column < _columns - 1 && _index < _total - 1:
        _highlight(_index + 1);
      case RemoteKey.right:
        // Holding the key stops at the end of the row.
        return press.isRepeat;
      case RemoteKey.up when _index >= _columns:
        _highlight(_index - _columns);
      case RemoteKey.channelUp:
        _highlight(_index >= _pageRows * _columns ? _index - _pageRows * _columns : column);
      case RemoteKey.channelDown:
        _highlight((_index + _pageRows * _columns).clamp(0, _total - 1));
      case RemoteKey.down when _index ~/ _columns < (_total - 1) ~/ _columns:
        // The last row may be shorter.
        _highlight((_index + _columns).clamp(0, _total - 1));
      case RemoteKey.down:
        // Holding the key stops at the last row.
        return press.isRepeat;
      case RemoteKey.select:
        if (!press.isRepeat) {
          final item = widget.items[_index];
          item == null ? unawaited(widget.items.retry(_index)) : widget.onSelect(item);
        }
      case RemoteKey.play || RemoteKey.playPause when !press.isRepeat:
        final item = widget.items[_index];
        return item != null && (widget.onPlay?.call(item) ?? false);
      case _:
        return false;
    }
    return true;
  }

  /// Moves the highlight far away, to a place that is still being looked for.
  Future<void> goTo(Future<int> place) async {
    final moves = ++_moves;
    final index = await place;
    if (mounted && moves == _moves && _total > 0) {
      _highlight(index.clamp(0, _total - 1), duration: Duration.zero, isGoal: true);
      _tellPlace();
    }
  }

  void _highlight(int index, {Duration duration = scrollDuration, bool isPointed = false, bool isGoal = false}) {
    if (isPointed && index == _index) {
      return;
    }

    _moves++;
    _isAtHead = false;
    _isAtGoal = isGoal;
    setState(() => _index = index);
    _id = widget.items[index]?.id;
    unawaited(widget.items.visit(index));
    if (!isPointed) {
      _scroll.reveal(duration: duration);
    }
    _announce();
  }

  void _stayInSight() {
    _isAtHead = _isAtGoal = false;
    final row = _scroll.lineInSight(_index ~/ _columns, extent: _rowExtent, before: _firstRow + _top);
    _highlight(min(row * _columns + _index % _columns, max(0, _total - 1)), isPointed: true);
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onHold: widget.onHold == null || _total == 0 ? null : _onHold,
    onFocusChange: _onFocusChange,
    child: _content(),
  );

  Widget _content() {
    if (_total > 0) {
      return _grid();
    }

    return widget.head == null
        ? _instead()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _head(),
              Expanded(child: _instead()),
            ],
          );
  }

  /// What is there while there are no cards.
  Widget _instead() {
    if (widget.items.failure case final Exception failure) {
      return MessagePanel(
        icon: AppIcons.error,
        message: describeError(failure),
        action: t('try_again'),
        isFocused: _hasFocus,
      );
    }

    return widget.items.total == null
        ? const Center(child: Spinner())
        : MessagePanel(
            message: widget.emptyMessage ?? t('library_empty'),
            action: widget.emptyAction?.label,
            isFocused: _hasFocus,
          );
  }

  /// It is the same one with and without cards. What has the remote there does not have it on them.
  Widget _head() => Focus(
    focusNode: _headNode,
    parentNode: Focus.maybeOf(context, createDependency: false),
    onFocusChange: _onHeadFocus,
    child: Measured(key: _headKey, onHeight: _onHeadHeight, child: widget.head!),
  );

  void _onHeadHeight(double height) {
    if (height == _headHeight) {
      return;
    }

    _headHeight = height;
    if (_index >= _columns) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scroll.reveal(duration: Duration.zero));
    }
  }

  Widget _grid() => CustomScrollView(
    key: _listKey,
    controller: _scroll,
    semanticChildCount: _total,
    slivers: [
      if (widget.head != null) SliverToBoxAdapter(child: _head()),
      SliverPadding(
        padding: Room.marginsOf(context).copyWith(top: _top, bottom: _bottom + _scroll.lower),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _columns,
            mainAxisExtent: _cardExtent,
            mainAxisSpacing: _rowGap,
            crossAxisSpacing: Room.of(context).cardGap,
          ),
          itemCount: _total,
          itemBuilder: _buildCard,
        ),
      ),
    ],
  );

  Widget _buildCard(BuildContext context, int index) {
    unawaited(widget.items.ensure(index));
    final item = widget.items[index];
    if (item != null) {
      markCards(_listKey);
    }
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: item == null
          ? EmptyCard(shape: widget.shape, size: _card, isFocused: _hasFocus && index == _index)
          : Pressable(
              onHighlight: ({required isPointed}) => _highlight(index, isPointed: isPointed),
              onPress: () => widget.onSelect(item),
              onHold: widget.onHold == null ? null : () => widget.onHold!(item),
              child: switch (widget.chosen) {
                final ChosenTitles chosen => Observe(
                  chosen.titles,
                  builder: (_, _) => _buildTitle(item, index, isChosen: chosen.isOn ? chosen.has(item) : null),
                ),
                null => _buildTitle(item, index),
              },
            ),
    );
  }

  Widget _buildTitle(BaseItemDto item, int index, {bool? isChosen}) => ItemCard(
    item: item,
    shape: widget.shape,
    size: _card,
    isFocused: _hasFocus && index == _index,
    hasTitle: widget.hasTitles,
    caption: widget.caption,
    isChosen: isChosen,
  );
}
