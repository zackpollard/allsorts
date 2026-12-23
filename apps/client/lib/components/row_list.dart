import 'dart:async';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'pressable.dart';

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
    this.top = Sizes.titleTop,
  });

  final int count;
  final int index;

  /// Height of one row with the gap after it.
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

  /// Room above the first row.
  final double top;

  @override
  State<RowList> createState() => _RowListState();
}

class _RowListState extends State<RowList> {
  final _scroll = ScrollController();
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(Duration.zero));
  }

  @override
  void didUpdateWidget(RowList old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index || (old.count == 0) != (widget.count == 0)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(old.count == 0 ? Duration.zero : scrollDuration));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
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

  /// Keeps the highlighted row near the middle.
  void _reveal(Duration duration) {
    if (!mounted || !_scroll.hasClients) {
      return;
    }

    final position = _scroll.position;
    final target = (widget.index + 0.5) * widget.extent - position.viewportDimension / 2;
    final offset = target.clamp(0.0, position.maxScrollExtent);
    if (duration == Duration.zero) {
      _scroll.jumpTo(offset);
    } else {
      unawaited(_scroll.animateTo(offset, duration: duration, curve: Curves.easeOutCubic));
    }
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onHold: widget.onHold == null || widget.count == 0 ? null : () => widget.onHold!(widget.index),
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.only(top: widget.top, bottom: Sizes.titleTop),
      itemExtent: widget.extent,
      itemCount: widget.count,
      itemBuilder: (context, index) {
        final isFocused = _hasFocus && index == widget.index;
        return Pressable(
          onPress: () {
            widget.onMove(index);
            widget.onSelect(index);
          },
          child: widget.builder(context, index, isFocused: isFocused) ?? EmptyRow(isFocused: isFocused),
        );
      },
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
            child: SizedBox.fromSize(size: pictureSize, child: picture),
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
                  Text(title, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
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
