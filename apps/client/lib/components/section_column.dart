import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../scope.dart';
import 'edges.dart';
import 'highlight_scroll.dart';

typedef SectionBuilder = Widget Function(FocusNode focusNode, {required bool isAutofocused});

class Section {
  const Section({
    required this.height,
    required this.builder,
    this.id,
    this.isAttached = false,
    this.isRow = false,
    this.canFocus = true,
  }) : isFlowing = false;

  /// As high as what is in it. Only before those with a height of their own where the column is [SectionColumn.isLazy].
  const Section.flowing({
    required this.builder,
    this.id,
    this.isAttached = false,
    this.isRow = false,
    this.canFocus = true,
  }) : height = 0,
       isFlowing = true;

  /// Nothing when it [isFlowing].
  final double height;

  /// Whether it is as high as what is in it.
  final bool isFlowing;
  final SectionBuilder builder;

  /// Keeps a section's state when others appear or disappear around it.
  final Object? id;

  /// Belongs to the section above it, so moving here does not scroll away from that one.
  final bool isAttached;

  /// Whether it is one of many alike. Going from one to the next moves the column no more than it has to.
  final bool isRow;

  /// Whether there is anything in it for the remote. Otherwise it is passed over.
  final bool canFocus;
}

/// Sections under each other. Up and down move between them and bring them into view.
///
/// Sections can come and go. The remote stays on the one it is on, or moves to the one that takes its place.
class SectionColumn extends StatefulWidget {
  const SectionColumn({
    super.key,
    required this.sections,
    this.firstNode,
    this.startId,
    this.isAutofocused = true,
    this.peek = 0,
    this.isLazy = false,
    this.isOpenEnded = false,
  });

  final List<Section> sections;

  /// Lets whatever is above send focus here. It goes to the section used last.
  final FocusNode? firstNode;

  /// The section the remote starts on. The first one, unless told otherwise.
  final Object? startId;
  final bool isAutofocused;

  /// How much of the section above stays visible.
  final double peek;

  /// Builds only the sections near the screen, for when there can be many. Those without a height of their own are always
  /// there.
  final bool isLazy;

  /// Whether down at its end is left to whatever is around it.
  final bool isOpenEnded;

  @override
  State<SectionColumn> createState() => _SectionColumnState();
}

class _SectionColumnState extends State<SectionColumn> {
  /// Enough to have the next section ready before the remote gets there.
  static const _readyAhead = ScrollCacheExtent.pixels(450);

  /// Below the last section, where fingers bring up by themselves what they want to see.
  static const _end = 24.0;

  late final _scroll = ListScroll(onHand: Hands.follow(context, _stayInSight));

  /// Rows that were scrolled away remember their place here, for as long as this column is there.
  final _places = PageStorageBucket();
  final _nodes = <Object, FocusNode>{};
  final _ownNode = FocusNode();
  late FocusNode _node = widget.firstNode ?? _ownNode;
  late int _index = _startIndex;

  /// Of the sections without a height of their own, once they were laid out.
  final _heights = <Object, double>{};
  late bool _isTouched;

  int get _startIndex => _nearest(widget.startId == null ? 0 : _indexOf(widget.startId!));

  @override
  void initState() {
    super.initState();
    _node.addListener(_forward);
    _addNodes();
    // What takes the place of something with focus has it from the start, and is not told.
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _forward() : null);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll.lower = WithinEdges.lowerOf(context);
    _isTouched = ServicesScope.maybeOf(context)?.platform.atHand.value.touch ?? false;
  }

  @override
  void didUpdateWidget(SectionColumn old) {
    super.didUpdateWidget(old);
    final newest = widget.firstNode ?? _ownNode;
    if (newest != _node) {
      _node.removeListener(_forward);
      _node = newest..addListener(_forward);
    }

    _addNodes();
    if (old.sections.isNotEmpty) {
      _follow(old.sections);
    }
    _forward();
    // After this frame, because what is on its way out still holds them.
    final gone = _nodes.keys.toSet().difference({for (final (index, _) in widget.sections.indexed) _id(index)});
    final nodes = [for (final id in gone) _nodes.remove(id)!];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final node in nodes) {
        node.dispose();
      }
    });
  }

  @override
  void dispose() {
    _node.removeListener(_forward);
    _scroll.dispose();
    _ownNode.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  static Object _idIn(List<Section> sections, int index) => sections[index].id ?? index;

  Object _id(int index) => _idIn(widget.sections, index);

  double _heightOf(int index) => switch (widget.sections[index]) {
    Section(isFlowing: true) => _heights[_id(index)] ?? 0,
    Section(:final height) => height,
  };

  double _topOf(int index) {
    var top = 0.0;
    for (var above = 0; above < index; above++) {
      top += _heightOf(above);
    }
    return top;
  }

  /// How far above it those go that have a height of their own. For the others see [_Above].
  static double _fixedAbove(List<Section> sections, int index) =>
      sections.take(index).fold(0, (sum, section) => sum + section.height);

  void _addNodes() {
    for (final (index, _) in widget.sections.indexed) {
      _nodes.putIfAbsent(_id(index), () => _newNode(_id(index)));
    }
  }

  FocusNode _newNode(Object id) {
    final node = FocusNode();
    return node..addListener(() {
      final index = node.hasFocus ? _indexOf(id) : -1;
      _index = index < 0 ? _index : index;
    });
  }

  int _indexOf(Object id) => [for (final (index, _) in widget.sections.indexed) _id(index)].indexOf(id);

  /// Keeps the section in use where it is while others come and go above it.
  void _follow(List<Section> old) {
    final id = _idIn(old, _index);
    final hadRemote = _hasRemote(_nodes[id]!);
    final before = _fixedAbove(old, _index);
    final index = _indexOf(id);
    _index = index < 0 ? _nearest(_index) : index;
    if (_scroll.hasClients && (hadRemote || _scroll.offset > 0)) {
      final offset = _scroll.offset + _fixedAbove(widget.sections, _index) - before;
      _scroll.position.correctPixels(offset < 0 ? 0 : offset);
    }
    if (index < 0 && hadRemote) {
      _node.requestFocus();
    }
  }

  /// Also when another screen is in front, and the remote comes back to that section after it.
  static bool _hasRemote(FocusNode section) {
    final last = section.enclosingScope?.focusedChild;
    return last == section || (last?.ancestors.contains(section) ?? false);
  }

  /// The section at [index], or else the closest one above it or below it that the remote can go to.
  int _nearest(int index) {
    final last = widget.sections.length - 1;
    final candidates = [for (var i = min(index, last); i >= 0; i--) i, for (var i = max(index, 0); i <= last; i++) i];
    return candidates.where((candidate) => widget.sections[candidate].canFocus).firstOrNull ?? 0;
  }

  /// Focus sent to the column as a whole belongs to one of its sections. The column holds it while there are none.
  void _forward() {
    if (_node.hasPrimaryFocus && widget.sections.isNotEmpty) {
      _nodes[_id(_index)]!.requestFocus();
    }
  }

  /// Goes on from a section in sight. The one before may be gone once it is scrolled away, and focus with it.
  void _stayInSight() {
    final height = _scroll.position.viewportDimension - _scroll.lower;
    final seen = <({int index, bool isWhole})>[];
    var top = -_scroll.offset;
    for (var index = 0; index < widget.sections.length && top < height; index++) {
      final bottom = top + _heightOf(index);
      if (bottom > 0) {
        seen.add((index: index, isWhole: top >= 0 && bottom <= height));
      }
      top = bottom;
    }
    if (seen.any((one) => one.index == _index)) {
      return;
    }

    final open = seen.where((one) => widget.sections[one.index].canFocus);
    final next = open.where((one) => one.isWhole).firstOrNull ?? open.firstOrNull;
    if (next == null) {
      return;
    }

    _index = next.index;
    if (_node.hasFocus) {
      _node.requestFocus();
    }
  }

  bool _onPress(RemotePress press) {
    final step = switch (press.key) {
      RemoteKey.up => -1,
      RemoteKey.down => 1,
      _ => 0,
    };
    if (step == 0 || widget.sections.isEmpty) {
      return false;
    }

    var target = _index + step;
    while (target >= 0 && target < widget.sections.length && !widget.sections[target].canFocus) {
      target += step;
    }
    if (target < 0) {
      return false;
    }

    if (target >= widget.sections.length) {
      return !widget.isOpenEnded;
    }

    _reveal(target);
    _nodes[_id(target)]!.requestFocus();
    return true;
  }

  bool _onTab(TabPress press) {
    if (!press.isEntering && widget.sections.isNotEmpty && goAmongTabStops(_nodes[_id(_index)]!, press)) {
      return true;
    }

    final open = [
      for (final (index, section) in widget.sections.indexed)
        if (section.canFocus) index,
    ];
    final next = press.from(open.indexOf(_index), count: open.length);
    if (next == null) {
      return false;
    }

    _reveal(open[next]);
    enterTabStop(_nodes[_id(open[next])]!, press);
    return true;
  }

  void _reveal(int index) {
    final offset = min(_placeFor(index), _scroll.position.maxScrollExtent);
    if (_nodes[_id(index)]!.parent == null) {
      // The key is held down and has overtaken the scrolling. The section can only take focus once it is built.
      _scroll.jumpTo(offset);
      return;
    }

    _scroll.animateTo(offset, duration: scrollDuration, curve: Curves.easeOutCubic);
  }

  double _placeFor(int index) {
    final (top, bottom) = (_topOf(index), _topOf(index + 1));
    final below = bottom + _scroll.lower - _scroll.position.viewportDimension;
    if (widget.sections[index].isRow) {
      // The next one is in sight as well, on either side.
      final next = bottom - top;
      return max(0, max(min(_scroll.destination, top - next), min(below + next, top)));
    }

    var anchor = index;
    while (anchor > 0 && widget.sections[anchor].isAttached) {
      anchor--;
    }
    final start = max(0.0, _topOf(anchor) - widget.peek);
    // Not all that belong together fit in a low window.
    return anchor < index ? max(start, min(below, top)) : start;
  }

  /// Lets the last section come up as far as the others, and always above the lower edge.
  double _spaceBelow(double viewport) => switch (widget.sections.lastOrNull) {
    null => 0,
    Section(isFlowing: false, :final height) when !_isTouched => max(_scroll.lower, viewport - widget.peek - height),
    _ => _scroll.lower + _end,
  };

  Widget _section(int index) {
    final id = _id(index);
    final Section(:height, :isFlowing, :builder) = widget.sections[index];
    final child = builder(_nodes[id]!, isAutofocused: widget.isAutofocused && index == _startIndex);
    // Only sections that are built again have to remember anything.
    final key = widget.isLazy && !isFlowing ? PageStorageKey(id) : ValueKey(id);
    return isFlowing
        ? _Measured(
            key: key,
            onHeight: (height) => _heights[id] = height,
            child: SizedBox(width: double.infinity, child: child),
          )
        : SizedBox(key: key, height: height, child: child);
  }

  int _countFlowing() => widget.sections.takeWhile((section) => section.isFlowing).length;

  int? _findPlace(Key key) {
    final index = _indexOf((key as PageStorageKey<Object>).value);
    return index < 0 ? null : index;
  }

  /// So many of the first ones, all of them always there.
  Widget _stack(int count) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [for (var index = 0; index < count; index++) _section(index)],
  );

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: _node,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onTab: _onTab,
    // A list in a section is somewhere in the middle of this one, and has nothing to keep free at its end.
    child: MediaQuery.removeViewPadding(
      context: context,
      removeBottom: true,
      child: PageStorage(
        bucket: _places,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final padding = EdgeInsets.only(bottom: _spaceBelow(constraints.maxHeight));
            return switch (_countFlowing()) {
              _ when !widget.isLazy => SingleChildScrollView(
                controller: _scroll,
                padding: padding,
                child: _stack(widget.sections.length),
              ),
              0 => ListView.builder(
                controller: _scroll,
                padding: padding,
                scrollCacheExtent: _readyAhead,
                itemCount: widget.sections.length,
                itemExtentBuilder: (index, _) => widget.sections.elementAtOrNull(index)?.height,
                findChildIndexCallback: _findPlace,
                itemBuilder: (context, index) => _section(index),
              ),
              final first => CustomScrollView(
                controller: _scroll,
                scrollCacheExtent: _readyAhead,
                slivers: [
                  _Above(child: _stack(first)),
                  SliverPadding(
                    padding: padding,
                    sliver: SliverVariedExtentList.builder(
                      itemCount: widget.sections.length - first,
                      itemExtentBuilder: (index, _) => widget.sections.elementAtOrNull(first + index)?.height,
                      findChildIndexCallback: (key) => switch (_findPlace(key)) {
                        final int index when index >= first => index - first,
                        _ => null,
                      },
                      itemBuilder: (context, index) => _section(first + index),
                    ),
                  ),
                ],
              ),
            };
          },
        ),
      ),
    ),
  );
}

/// Tells how high it is each time that it is laid out.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({super.key, required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) => renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);

  ValueChanged<double> onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}

/// What is above all rows and as high as it needs to be. The rows stay in their place when that changes out of sight, and
/// are never scrolled away because it got lower.
class _Above extends SliverToBoxAdapter {
  const _Above({required super.child});

  @override
  RenderSliverToBoxAdapter createRenderObject(BuildContext context) => _RenderAbove();
}

class _RenderAbove extends RenderSliverToBoxAdapter {
  double _height = 0;

  @override
  void performLayout() {
    final (before, offset) = (_height, constraints.scrollOffset);
    super.performLayout();
    _height = child!.size.height;
    final change = offset >= before ? _height - before : min(0.0, _height - offset);
    if (before > 0 && change != 0) {
      geometry = SliverGeometry(scrollOffsetCorrection: change);
    }
  }
}
