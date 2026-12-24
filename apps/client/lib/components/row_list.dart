import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'edges.dart';
import 'highlight_scroll.dart';
import 'play_picture.dart';
import 'pressable.dart';
import 'room.dart';
import 'room_text.dart';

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
    this.onPlay,
    this.isAutofocused = false,
    this.top,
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

  /// For the play key. Returns whether it was used.
  final bool Function(int index)? onPlay;
  final FocusNode focusNode;
  final bool isAutofocused;

  /// Room above the first row. As above the title of a page, unless told otherwise.
  final double? top;

  @override
  State<RowList> createState() => _RowListState();
}

class _RowListState extends State<RowList> {
  late final _scroll = HighlightScroll(_offsetIn, extentOf: () => _extent, onHand: Hands.follow(context, _stayInSight));
  bool _hasFocus = false;
  late Room _room;
  late double _growth;

  /// The row that the mouse brought the highlight to. The list stays where it is for that.
  int? _pointed;

  double get _top => widget.top ?? _room.titleTop;

  double get _extent => widget.extent * _growth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _room = Room.of(context);
    _growth = RoomText.growthOf(context);
    _scroll.lower = WithinEdges.lowerOf(context);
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
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    _pointed = null;
    final index = widget.index;
    switch (press.key) {
      case RemoteKey.up when index > 0:
        widget.onMove(index - 1);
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

  void _stayInSight() => _highlight(
    min(_scroll.lineInSight(widget.index, extent: _extent, before: _top), max(0, widget.count - 1)),
    isPointed: true,
  );

  /// Keeps the highlighted row near the middle.
  double _offsetIn(double viewport) => (widget.index + 0.5) * _extent - viewport / 2;

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onHold: widget.onHold == null || widget.count == 0 ? null : () => widget.onHold!(widget.index),
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: RowWidth(
      child: ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.only(top: _top, bottom: Sizes.titleTop + _scroll.lower),
        itemExtent: _extent,
        itemCount: widget.count,
        itemBuilder: (context, index) {
          final isFocused = _hasFocus && index == widget.index;
          return Pressable(
            onHighlight: ({required isPointed}) => _highlight(index, isPointed: isPointed),
            onPress: () => widget.onSelect(index),
            onHold: widget.onHold == null ? null : () => widget.onHold!(index),
            child: widget.builder(context, index, isFocused: isFocused) ?? EmptyRow(isFocused: isFocused),
          );
        },
      ),
    ),
  );
}

/// Keeps rows from getting too wide to be read across, at the start of the room there is.
class RowWidth extends StatelessWidget {
  const RowWidth({super.key, this.padding = 0, required this.child});

  /// Beside the rows, as part of the [child].
  final double padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.topStart,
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
    this.text,
    this.trailing,
    this.beside,
    this.onPlay,
    this.isLoading = false,
    this.isLifted = false,
  });

  final Widget picture;
  final Size pictureSize;
  final String title;

  /// Whether the title is still on its way. A bar holds its place.
  final bool isLoading;
  final String? detail;

  /// Up to two lines below.
  final String? text;

  /// At the far end, such as a length.
  final String? trailing;

  /// Takes nearly half of the row.
  final Widget? beside;

  /// See [PictureCard.onPlay].
  final VoidCallback? onPlay;
  final bool isFocused;

  /// While it is being moved.
  final bool isLifted;

  @override
  Widget build(BuildContext context) => Semantics(
    label: title,
    selected: isFocused,
    child: Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: isFocused ? Palette.surfaceRaised : Palette.clear,
        borderRadius: BorderRadius.circular(Sizes.radius),
        border: Border.all(color: isLifted ? Palette.accent : (isFocused ? Palette.focus : Palette.clear), width: 3),
      ),
      child: Row(
        spacing: 18,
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
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                if (isLoading)
                  const _TextBar()
                else
                  ExcludeSemantics(
                    child: Text(title, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                if (detail case final String detail when detail.isNotEmpty)
                  Text(detail, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (text case final String text when text.isNotEmpty)
                  Text(
                    text,
                    style: TextStyles.small.copyWith(fontWeight: FontWeight.w400, height: 1.35),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (trailing case final String trailing) Text(trailing, style: TextStyles.small),
          if (beside case final Widget beside) Expanded(flex: 4, child: beside),
        ],
      ),
    ),
  );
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
