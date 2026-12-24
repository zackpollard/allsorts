import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import 'edges.dart';
import 'highlight_scroll.dart';
import 'pressable.dart';
import 'room.dart';
import 'row_ends.dart';

/// Things side by side, as one stop for the remote. Keeps its place when you leave and come back.
class CardRow extends StatefulWidget {
  const CardRow({
    super.key,
    required this.count,
    required this.extent,
    required this.height,
    required this.builder,
    required this.onSelect,
    this.onHold,
    this.onPlay,
    this.onHighlight,
    this.onFocusChange,
    this.onTab,
    this.focusNode,
    this.isAutofocused = false,
    this.initialIndex = 0,
    this.restartOn,
    this.isCentred = false,
    this.margins,
    this.idOf,
    this.heirOf,
  });

  final int count;

  /// Lets the highlight stay on the same card when others come or go before it. Null for one that is still loading.
  final Object? Function(int index)? idOf;

  /// Which card has the highlight after one that has left the row. Without one it stays in the same place.
  final Object? Function(Object id)? heirOf;

  /// Width of one card with the gap after it.
  final double extent;
  final double height;
  final Widget Function(BuildContext context, int index, {required bool isFocused}) builder;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onHold;

  /// For the play key. Returns whether it was used.
  final bool Function(int index)? onPlay;

  /// Called for the highlighted card whenever the row has focus.
  final ValueChanged<int>? onHighlight;
  final ValueChanged<bool>? onFocusChange;

  /// See [RemoteArea.onTab].
  final bool Function(TabPress press)? onTab;
  final FocusNode? focusNode;
  final bool isAutofocused;

  /// Where the highlight starts. May change when the cards arrive in place of those that were loading.
  final int initialIndex;

  /// Sends the highlight to [initialIndex] once more each time this changes.
  final Object? restartOn;

  /// Puts a row that is shorter than the screen in the middle.
  final bool isCentred;

  /// Beside the first and the last one. Those of a page, unless told otherwise.
  final EdgeInsetsDirectional? margins;

  @override
  State<CardRow> createState() => _CardRowState();
}

/// Where the remote was, and on which card.
typedef _Place = ({int index, Object? id, Object? restartOn});

class _CardRowState extends State<CardRow> {
  /// Of rows that are built only when needed, for those that have scrolled out of sight.
  late final PageStorageBucket? _places = PageStorage.maybeOf(context);
  late int _index;
  late HighlightScroll _scroll = _newScroll();

  /// The card the remote was on last. While cards are loading, this is still the one from before.
  Object? _id;
  bool _hasFocus = false;
  late EdgeInsetsDirectional _margins;

  /// Whether the remote was ever here. Until then the row stays at its start.
  bool _isUsed = false;

  HighlightScroll _newScroll() => HighlightScroll(_offsetIn, onHand: Hands.follow(context, _stayInSight));

  int _clamp(int index) => index.clamp(0, widget.count == 0 ? 0 : widget.count - 1);

  @override
  void initState() {
    super.initState();
    if (_places?.readState(context) case final _Place place when place.restartOn == widget.restartOn) {
      _id = place.id;
      _index = _find(_id, before: place.index);
      _isUsed = true;
    } else {
      _index = _clamp(widget.initialIndex);
    }
    _noteCard();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _margins = widget.margins ?? Room.marginsOf(context);
  }

  @override
  void didUpdateWidget(CardRow old) {
    super.didUpdateWidget(old);
    final before = _index;
    final isLate = widget.idOf != null && _id == null && old.initialIndex != widget.initialIndex;
    if (isLate || old.restartOn != widget.restartOn) {
      _index = _clamp(widget.initialIndex);
      _id = null;
      _noteCard();
    }
    _follow();
    if (_index != before) {
      _isLoading(old) ? _startList() : WidgetsBinding.instance.addPostFrameCallback((_) => _jump());
    }
    if (_hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _announce());
    }
  }

  /// Things leave the row, such as a film once watched, and others come before the highlighted one.
  void _follow() {
    _index = _isUsed ? _find(_id, before: _index) : _clamp(_index);
    _noteCard();
    if (_isUsed) {
      _keepPlace();
    }
  }

  /// The cards that take the place of those that were loading get a list of their own, at the right place from the
  /// start. So nothing before that is built, and no picture asked for in vain.
  void _startList() {
    final old = _scroll;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    _scroll = _newScroll();
  }

  static bool _isLoading(CardRow row) => row.count > 0 && row.idOf != null && row.idOf!(0) == null;

  /// Where the card is that was the one at [before], or the one that takes its place.
  int _find(Object? id, {required int before}) {
    final index = _clamp(before);
    final idOf = widget.idOf;
    if (idOf == null || id == null || (widget.count > 0 && idOf(index) == id)) {
      return index;
    }

    int? find(Object? id) =>
        id == null ? null : Iterable<int>.generate(widget.count).where((index) => idOf(index) == id).firstOrNull;
    return find(id) ?? find(widget.heirOf?.call(id)) ?? index;
  }

  void _noteCard() => _id = (widget.count == 0 ? null : widget.idOf?.call(_index)) ?? _id;

  void _keepPlace() => _places?.writeState(context, (index: _index, id: _id, restartOn: widget.restartOn));

  void _jump() {
    if (_scroll.hasClients) {
      _scroll.jumpTo(_offset);
    }
  }

  /// The list learns how long it is only when it is laid out, and does not do that for cards out of sight. So this
  /// counts for itself.
  double _offsetIn(double viewport) {
    final end = widget.count * widget.extent + _margins.horizontal - viewport;
    return min(_index * widget.extent, max(0, end));
  }

  double get _offset => _offsetIn(_scroll.position.viewportDimension);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when _index > 0:
        _highlight(_index - 1);
      case RemoteKey.right when _index < widget.count - 1:
        _highlight(_index + 1);
      case RemoteKey.left:
        // Holding the key stops at the start of the row.
        return press.isRepeat;
      case RemoteKey.right:
        break;
      case RemoteKey.select when widget.count > 0:
        if (!press.isRepeat) {
          widget.onSelect(_index);
        }
      case RemoteKey.play || RemoteKey.playPause when widget.count > 0 && !press.isRepeat:
        return widget.onPlay?.call(_index) ?? false;
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index, {bool isPointed = false}) {
    if (isPointed && index == _index && _isUsed) {
      return;
    }

    setState(() => _index = index);
    _noteCard();
    _isUsed = true;
    _keepPlace();
    if (!isPointed) {
      _scroll.animateTo(_offset, duration: scrollDuration, curve: Curves.easeOutCubic);
    }
    _announce();
  }

  void _stayInSight() => _highlight(
    min(_scroll.lineInSight(_index, extent: widget.extent, before: _margins.start), max(0, widget.count - 1)),
    isPointed: true,
  );

  void _announce() {
    if (mounted && widget.count > 0) {
      widget.onHighlight?.call(_index);
    }
  }

  void _onFocusChange(bool hasFocus) {
    setState(() => _hasFocus = hasFocus);
    widget.onFocusChange?.call(hasFocus);
    if (hasFocus) {
      _isUsed = true;
      _announce();
    }
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onHold: widget.onHold == null ? null : () => widget.onHold!(_index),
    onFocusChange: _onFocusChange,
    onTab: widget.onTab,
    child: SizedBox(
      height: widget.height,
      child: RowEnds(
        extent: widget.extent,
        margin: RowEnds.usualMargin.add(WithinEdges.of(context).copyWith(top: 0, bottom: 0)),
        // At the middle of the pictures.
        alignment: -0.2,
        child: Align(
          alignment: widget.isCentred ? AlignmentDirectional.center : AlignmentDirectional.centerStart,
          child: ListView.builder(
            key: ObjectKey(_scroll),
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            shrinkWrap: widget.isCentred,
            // Focused cards grow past the edge of the row.
            clipBehavior: Clip.none,
            padding: _margins,
            itemExtent: widget.extent,
            itemCount: widget.count,
            itemBuilder: (context, index) => Align(
              alignment: AlignmentDirectional.topStart,
              child: Pressable(
                onHighlight: ({required isPointed}) => _highlight(index, isPointed: isPointed),
                onPress: () => widget.onSelect(index),
                onHold: widget.onHold == null ? null : () => widget.onHold!(index),
                child: widget.builder(context, index, isFocused: _hasFocus && index == _index),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
