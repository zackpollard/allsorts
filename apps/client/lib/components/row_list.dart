import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'edges.dart';
import 'highlight_scroll.dart';
import 'measured.dart';
import 'play_picture.dart';
import 'pressable.dart';
import 'room.dart';
import 'room_text.dart';
import 'row_pull.dart';
import 'row_tools.dart';

/// Has the list in it, a [RowList] or an `OptionList`, begin with a [head] that scrolls away with the rows. The remote goes
/// there by itself, and the list stays at its top until someone is on its rows.
class ListHead extends InheritedWidget {
  const ListHead({super.key, required Widget this.head, this.start = 0, this.hasStop = true, required super.child});

  /// For what is in the head of a list, which can have a list of its own.
  const ListHead._none({required super.child}) : head = null, start = 0, hasStop = false;

  final Widget? head;

  /// Where the list begins. Null for the row that is highlighted, or would be.
  final double? start;

  /// Whether something in it is for the remote. Otherwise that begins on the rows, as in a list without a head.
  final bool hasStop;

  static Widget? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ListHead>()?.head;

  static bool hasStopIn(BuildContext context) => context.getInheritedWidgetOfExactType<ListHead>()?.hasStop ?? false;

  @override
  bool updateShouldNotify(ListHead old) => head != old.head;
}

/// The head of a list as a part of that. It has the remote for itself: then the rows do not have it.
class ListHeadSliver extends StatelessWidget {
  const ListHeadSliver({
    super.key,
    required this.node,
    required this.around,
    required this.onHeight,
    required this.child,
  });

  /// Has the focus while something in the head has it.
  final FocusNode node;

  /// What the list itself is in.
  final FocusNode? around;
  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Focus(
      focusNode: node,
      parentNode: around,
      child: Measured(
        onHeight: onHeight,
        child: ListHead._none(child: child),
      ),
    ),
  );
}

/// What takes the place of a list, such as that it is on its way or empty, below the [ListHead] that it has.
class UnderListHead extends StatelessWidget {
  const UnderListHead({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => switch (ListHead.of(context)) {
    null => child,
    final head => CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: ListHead._none(child: head)),
        // As a SliverFillRemaining, but that asks how high the child would like to be, and a row of buttons cannot say.
        SliverLayoutBuilder(
          builder: (_, room) => SliverToBoxAdapter(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: max(0, room.viewportMainAxisExtent - room.precedingScrollExtent)),
              child: child,
            ),
          ),
        ),
      ],
    ),
  };
}

/// Wide rows under each other, as one stop for the remote. They are built as they come into view, so there
/// can be thousands. Whoever shows the list keeps [index], and can move the highlight with it.
class RowList extends StatefulWidget {
  const RowList({
    super.key,
    required this.count,
    required this.index,
    required this.extent,
    required this.builder,
    required this.onMove,
    required this.onSelect,
    required this.focusNode,
    this.onHold,
    this.onMore,
    this.onPlay,
    this.isAutofocused = false,
    this.top,
    this.pull,
  });

  final int count;
  final int index;

  /// Height of one row with the gap after it, with texts of the usual size.
  final double extent;

  /// Builds a row. Null for one that is still loading.
  final Widget? Function(BuildContext context, int index, {required bool isFocused}) builder;
  final ValueChanged<int> onMove;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onHold;

  /// Where there are fingers, rows have a button for it. Nobody sees what holding a row does.
  final ValueChanged<int>? onMore;

  /// For the play key. Returns whether it was used.
  final bool Function(int index)? onPlay;
  final FocusNode focusNode;
  final bool isAutofocused;

  /// Room above the first row. As above the title of a page, unless told otherwise. A [ListHead] has its own.
  final double? top;

  /// Where there are fingers, rows have a grip with it.
  final RowPull? pull;

  @override
  State<RowList> createState() => _RowListState();
}

class _RowListState extends State<RowList> with SingleTickerProviderStateMixin {
  late final _scroll = HighlightScroll(_offsetIn, extentOf: () => _extent, onHand: Hands.follow(context, _stayInSight));
  PulledRow? _pulledRow;
  bool _hasFocus = false;
  late Room _room;
  late double _growth;
  Widget? _head;

  /// Whether there are fingers, which have a button and a grip on each row.
  bool _isTouched = false;
  final _headNode = FocusNode(canRequestFocus: false, skipTraversal: true);

  /// Of what the list begins with, once that was laid out.
  double _headHeight = 0;

  /// See [ListHead.start].
  late final _start = context.getInheritedWidgetOfExactType<ListHead>()?.start;

  /// Until it is there. For a row, the height of what is above all of them has to be known.
  bool _isStarting = true;

  /// The row that the mouse or a finger brought the highlight to. The list stays where it is for that.
  int? _pointed;

  PulledRow get _pulled => _pulledRow ??= PulledRow(
    vsync: this,
    lift: _lift,
    boxOf: () =>
        (box: context.findRenderObject()! as RenderBox, height: _scroll.position.viewportDimension - _scroll.lower),
    topOf: (index) => _top + index * _extent - _scroll.offset,
    onChange: () => setState(() {}),
    onMove: _pullTo,
    scrollBy: _scrollBy,
  );

  bool get _isPulling => _pulledRow?.top != null;

  double get _top => _head == null ? widget.top ?? _room.titleTop : _headHeight;

  double get _extent => widget.extent * _growth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _room = Room.of(context);
    _growth = RoomText.growthOf(context);
    _head = ListHead.of(context);
    _scroll.lower = WithinEdges.lowerOf(context);
    _isTouched = Hands.canTouch(context);
  }

  @override
  void didUpdateWidget(RowList old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index && widget.index != _pointed || (old.count == 0) != (widget.count == 0)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scroll.reveal(duration: old.count == 0 ? Duration.zero : scrollDuration),
      );
    }
  }

  @override
  void dispose() {
    _pulledRow?.dispose();
    _headNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    _pointed = null;
    final index = widget.index;
    switch (press.key) {
      case RemoteKey.up when index > 0:
        widget.onMove(index - 1);
      case RemoteKey.up when _head != null:
        _scroll.moveBy(-_scroll.destination);
        return false;
      case RemoteKey.down when index < widget.count - 1:
        widget.onMove(index + 1);
      case RemoteKey.down:
        break;
      case RemoteKey.select when index < widget.count:
        if (!press.isRepeat) {
          widget.onSelect(index);
        }
      case RemoteKey.play || RemoteKey.playPause when index < widget.count && !press.isRepeat:
        return widget.onPlay?.call(index) ?? false;
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index, {required bool isPointed}) {
    _pointed = isPointed ? index : null;
    if (!isPointed || index != widget.index) {
      widget.onMove(index);
    }
  }

  RowPull? _lift(int index) {
    final pull = widget.pull;
    if (pull == null || !pull.onLift(index)) {
      return null;
    }

    _pointed = index;
    return pull;
  }

  /// Whichever row the pulled one lies on most gives way to it.
  void _pullTo(double top) {
    final place = ((top + _scroll.offset - _top) / _extent).round().clamp(0, widget.count - 1);
    if (place != _pointed) {
      _highlight(place, isPointed: true);
    }
  }

  void _scrollBy(double distance) =>
      _scroll.jumpTo((_scroll.offset + distance).clamp(0, _scroll.position.maxScrollExtent));

  void _stayInSight() {
    _highlight(
      min(_scroll.lineInSight(widget.index, extent: _extent, before: _top), max(0, widget.count - 1)),
      isPointed: true,
    );
    if (_headNode.hasFocus && _hasGone(primaryFocus!)) {
      widget.focusNode.requestFocus();
    }
  }

  /// Whether it begins above what is in sight of the list.
  bool _hasGone(FocusNode node) =>
      node.rect.top < (context.findRenderObject()! as RenderBox).localToGlobal(Offset.zero).dy;

  /// Keeps the highlighted row near the middle. A list with a head stays where it is while nobody is on its rows.
  double _offsetIn(double viewport) {
    final offset = (widget.index + 0.5) * _extent - viewport / 2;
    return switch (_head) {
      null => offset,
      _ when _hasFocus => _headHeight + offset,
      _ when _isStarting => _start ?? _headHeight + offset,
      _ => _scroll.offset,
    };
  }

  void _onFocusChange(bool hasFocus) {
    setState(() => _hasFocus = hasFocus);
    if (_head != null && hasFocus && _pointed == null) {
      _scroll.reveal();
    }
  }

  void _onHeadHeight(double height) {
    final isOther = height != _headHeight;
    _headHeight = height;
    if (isOther && (_hasFocus || _isStarting) && _pointed == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scroll.reveal(duration: Duration.zero);
        _isStarting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = Sizes.titleTop + _scroll.lower;
    return RemoteArea(
      focusNode: widget.focusNode,
      isAutofocused: widget.isAutofocused && !ListHead.hasStopIn(context),
      onPress: _onPress,
      onHold: widget.onHold == null || widget.count == 0 ? null : () => widget.onHold!(widget.index),
      onFocusChange: _onFocusChange,
      child: RowWidth(
        child: _withPulled(switch (_head) {
          null => ListView.builder(
            controller: _scroll,
            padding: EdgeInsets.only(top: _top, bottom: bottom),
            itemExtent: _extent,
            itemCount: widget.count,
            itemBuilder: _buildRow,
          ),
          final head => CustomScrollView(
            controller: _scroll,
            slivers: [
              ListHeadSliver(
                node: _headNode,
                around: Focus.maybeOf(context, createDependency: false),
                onHeight: _onHeadHeight,
                child: head,
              ),
              SliverPadding(
                padding: EdgeInsets.only(bottom: bottom),
                sliver: SliverFixedExtentList.builder(
                  itemExtent: _extent,
                  itemCount: widget.count,
                  itemBuilder: _buildRow,
                ),
              ),
            ],
          ),
        }),
      ),
    );
  }

  /// The row under the finger lies on the others.
  Widget _withPulled(Widget list) => widget.pull == null
      ? list
      : Stack(
          children: [
            list,
            if (_isPulling)
              ListenableBuilder(
                listenable: _pulled,
                builder: (_, row) => Positioned(top: _pulled.top ?? 0, left: 0, right: 0, height: _extent, child: row!),
                child: IgnorePointer(child: _buildLine(context, widget.index, isFocused: true)),
              ),
          ],
        );

  Widget _buildRow(BuildContext context, int index) {
    if (_isPulling && index == widget.index) {
      return const SizedBox();
    }

    final isFocused = _hasFocus && index == widget.index;
    return Pressable(
      onHighlight: ({required isPointed}) => _highlight(index, isPointed: isPointed),
      onPress: () => widget.onSelect(index),
      onHold: widget.onHold == null ? null : () => widget.onHold!(index),
      child: _buildLine(context, index, isFocused: isFocused),
    );
  }

  Widget _buildLine(BuildContext context, int index, {required bool isFocused}) {
    final row = widget.builder(context, index, isFocused: isFocused);
    if (row == null) {
      return EmptyRow(isFocused: isFocused);
    }

    return !_isTouched || (widget.onMore == null && widget.pull == null)
        ? row
        : RowTools(
            extent: _extent,
            onMore: widget.onMore == null
                ? null
                // A screen reader presses it without going to the row before.
                : () {
                    _highlight(index, isPointed: true);
                    widget.onMore!(index);
                  },
            grip: widget.pull == null ? null : RowGrip(row: _pulled, index: index),
            child: row,
          );
  }
}

/// Keeps rows from getting too wide to be read across, at the start of the room there is.
class RowWidth extends StatelessWidget {
  const RowWidth({super.key, this.padding = 0, this.isFitted = false, required this.child});

  /// Beside the rows, as part of the [child].
  final double padding;

  /// Whether it is no higher than the rows.
  final bool isFitted;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.topStart,
    heightFactor: isFitted ? 1 : null,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: Sizes.widestRow + padding),
      child: child,
    ),
  );
}

/// Holds the place of a row that is still loading.
class EmptyRow extends StatelessWidget {
  const EmptyRow({super.key, required this.isFocused});

  final bool isFocused;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    decoration: BoxDecoration(
      color: Palette.surface,
      borderRadius: BorderRadius.circular(Sizes.radius),
      border: Border.all(color: isFocused ? Palette.focus : Palette.clear, width: 3),
    ),
  );
}

/// One row: a picture with text beside it.
class PictureRow extends StatelessWidget {
  const PictureRow({
    super.key,
    required this.picture,
    required this.pictureSize,
    required this.title,
    required this.isFocused,
    this.detail,
    this.sign,
    this.text,
    this.trailing,
    this.beside,
    this.onPlay,
    this.isLoading = false,
    this.isLifted = false,
  });

  static const _leastHeight = 58.0;
  static const _padding = 9.0;
  static const _border = 3.0;

  /// Between lines on a narrow page.
  static const _tightGap = 1.0;

  final Widget picture;
  final Size pictureSize;
  final String title;

  /// Whether the title is still on its way. A bar holds its place.
  final bool isLoading;
  final String? detail;

  /// Stands before that.
  final Widget? sign;

  /// Up to two lines below.
  final String? text;

  /// At the far end, such as a length.
  final String? trailing;

  /// Takes nearly half of the row. On a narrow page it is below the words, which have one line each then.
  final Widget? beside;

  /// See [PictureCard.onPlay].
  final VoidCallback? onPlay;
  final bool isFocused;

  /// While it is being moved.
  final bool isLifted;

  /// How far the picture is from the edge of the row, for the highlight around it.
  static const inset = _padding + _border;

  /// As large as a wide [picture] of such a size can be beside texts of this size.
  static Size fitPicture(BuildContext context, Size picture) =>
      Room.of(context).isNarrow && RoomText.isLarge(context) ? picture * (_leastHeight / picture.height) : picture;

  /// How high a row with such a [picture] is, with the gap after it and texts of the usual size.
  static double extentOf(BuildContext context, Size picture) => picture.height + (Room.of(context).isNarrow ? 19 : 34);

  @override
  Widget build(BuildContext context) {
    final Room(:isNarrow) = Room.of(context);
    return Semantics(
      label: title,
      selected: isFocused,
      child: Container(
        margin: EdgeInsets.only(bottom: isNarrow ? 5 : 10),
        padding: isNarrow
            ? const EdgeInsets.symmetric(horizontal: _padding, vertical: 3)
            : const EdgeInsets.all(_padding),
        decoration: BoxDecoration(
          color: isFocused ? Palette.surfaceRaised : Palette.clear,
          borderRadius: BorderRadius.circular(Sizes.radius),
          border: Border.all(
            color: isLifted ? Palette.accent : (isFocused ? Palette.focus : Palette.clear),
            width: _border,
          ),
        ),
        child: Row(
          spacing: isNarrow ? 14 : 18,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox.fromSize(
                size: pictureSize,
                child: onPlay == null ? picture : PlayPicture(name: title, onPlay: onPlay!, child: picture),
              ),
            ),
            Expanded(
              flex: 5,
              child: switch (beside) {
                final Widget below when isNarrow => Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [_buildWords(isTight: true), below],
                ),
                _ when isNarrow => LayoutBuilder(
                  builder: (context, constraints) => _buildTightWords(context, constraints.biggest),
                ),
                _ => _buildWords(),
              },
            ),
            if (trailing case final String trailing) Text(trailing, style: TextStyles.small),
            if (beside case final Widget beside when !isNarrow) Expanded(flex: 4, child: beside),
          ],
        ),
      ),
    );
  }

  Widget _buildDetail(Widget detail) => sign == null
      ? detail
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            sign!,
            Flexible(child: detail),
          ],
        );

  Widget _buildWords({int titleLines = 1, int detailLines = 1, int textLines = 2, bool isTight = false}) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: isTight ? _tightGap : 3,
    children: [
      if (isLoading)
        const _TextBar()
      else
        ExcludeSemantics(
          child: Text(title, style: TextStyles.label, maxLines: titleLines, overflow: TextOverflow.ellipsis),
        ),
      if (detail case final String detail when detail.isNotEmpty)
        _buildDetail(Text(detail, style: TextStyles.small, maxLines: detailLines, overflow: TextOverflow.ellipsis)),
      if (text case final String text when text.isNotEmpty && textLines > 0)
        Text(
          text,
          style: TextStyles.small.copyWith(fontWeight: FontWeight.w400, height: isTight ? 1.25 : 1.35),
          maxLines: textLines,
          overflow: TextOverflow.ellipsis,
        ),
    ],
  );

  /// The name comes first: it may go on in another line, and takes that from what is below it. Large words leave the
  /// [text] no room.
  Widget _buildTightWords(BuildContext context, Size room) {
    final (:width, :height) = measureText(
      title,
      TextStyles.label,
      context,
      (name) => (width: name.width, height: name.height),
    );
    final isLong = width > room.width;
    if (!RoomText.isLarge(context) && (text?.isNotEmpty ?? false)) {
      return _buildWords(titleLines: 2, textLines: isLong ? 1 : 2, isTight: true);
    }

    final line = measureText('', TextStyles.small, context, (text) => text.height);
    final left = room.height - height * (isLong ? 2 : 1) - _tightGap;
    return _buildWords(titleLines: 2, detailLines: left < line * 2 ? 1 : 2, textLines: 0, isTight: true);
  }
}

/// Holds the place of a name that is on its way.
class _TextBar extends StatelessWidget {
  const _TextBar();

  @override
  Widget build(BuildContext context) => Container(
    width: 220,
    height: 12,
    margin: const EdgeInsets.symmetric(vertical: 5),
    decoration: BoxDecoration(color: Palette.surfaceRaised, borderRadius: BorderRadius.circular(6)),
  );
}
