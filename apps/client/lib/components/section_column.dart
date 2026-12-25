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
import 'room.dart';

typedef SectionBuilder = Widget Function(FocusNode focusNode, {required bool isAutofocused});

/// Which of many lines someone is at. In one form of a page each of them is a section, in another they are all in one.
class RowPlace {
  /// Null until someone was there.
  int? line;
}

class Section {
  const Section({
    required this.height,
    required this.builder,
    this.id,
    this.isAttached = false,
    this.isRow = false,
    this.canFocus = true,
    this.place,
    this.line,
  }) : isFlowing = false;

  /// As high as what is in it. Only before those with a height of their own where the column is [SectionColumn.isLazy].
  const Section.flowing({
    required this.builder,
    this.id,
    this.isAttached = false,
    this.isRow = false,
    this.canFocus = true,
  }) : height = 0,
       isFlowing = true,
       place = null,
       line = null;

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

  /// Of the lines that this is one of, or holds all of. That says which section takes its place when the page gets another
  /// form.
  final RowPlace? place;

  /// Which of those lines it is. Null for all of them.
  final int? line;
}

/// Where someone was on a page when it got another [Room].
class _Mark {
  _Mark({required this.id, required this.section, required this.top, required this.room})
    : line = section.line ?? section.place?.line;

  final Object id;
  final Section section;
  final int? line;

  /// Where in sight it began. Null at the top of the page, for whoever has nothing highlighted.
  final double? top;
  final Room room;

  /// Whether the page is there again. What it had there may still have to be loaded.
  bool isReached = false;
}

/// Sections under each other. Up and down move between them and bring them into view.
///
/// Sections can come and go. The remote stays on the one it is on, or moves to the one that takes its place. When the page
/// gets another [Room], that one stays in sight.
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

  late final _scroll = PlacedScroll(_findPlace, onHand: Hands.follow(context, _stayInSight));

  /// Rows that were scrolled away remember their place here, for as long as this column is there.
  final _places = PageStorageBucket();
  final _nodes = <Object, FocusNode>{};

  /// What is in a section goes along when the page gets a form in which that is as high as it needs to be, or no more. A
  /// TV has one form.
  final _contents = <Object, GlobalKey>{};
  final _ownNode = FocusNode();
  late FocusNode _node = widget.firstNode ?? _ownNode;

  /// The section in use.
  late int _index = _startIndex;
  late Room _room = Room.of(context);

  /// Kept until someone goes on from there, so that turning a device back leads back.
  _Mark? _mark;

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
    _noteRoom(widget.sections);
    _scroll.lower = WithinEdges.lowerOf(context);
    _isTouched = ServicesScope.maybeOf(context)?.platform.atHand.value.touch ?? false;
  }

  @override
  void didUpdateWidget(SectionColumn old) {
    super.didUpdateWidget(old);
    _noteRoom(old.sections);
    final newest = widget.firstNode ?? _ownNode;
    if (newest != _node) {
      _node.removeListener(_forward);
      _node = newest..addListener(_forward);
    }

    _addNodes();
    if (old.sections.isNotEmpty) {
      _follow(old.sections);
    }
    if (_isPlacing) {
      _endPlacing();
    }
    _forward();
    // After this frame, because what is on its way out still holds them.
    final gone = _nodes.keys.toSet().difference({for (final (index, _) in widget.sections.indexed) _id(index)});
    final nodes = [for (final id in gone) _nodes.remove(id)!];
    gone.forEach(_contents.remove);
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

  double _heightIn(List<Section> sections, int index) => switch (sections[index]) {
    Section(isFlowing: true) => _heights[_idIn(sections, index)] ?? 0,
    Section(:final height) => height,
  };

  double _topIn(List<Section> sections, int index) {
    var top = 0.0;
    for (var above = 0; above < index; above++) {
      top += _heightIn(sections, above);
    }
    return top;
  }

  double _topOf(int index) => _topIn(widget.sections, index);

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
      if (index >= 0 && index != _index) {
        _mark = null;
        _use(widget.sections, index);
      }
    });
  }

  void _use(List<Section> sections, int index) {
    _index = index;
    if (sections.elementAtOrNull(index) case Section(:final RowPlace place, :final int line)) {
      place.line = line;
    }
  }

  int _indexOf(Object id) => [for (final (index, _) in widget.sections.indexed) _id(index)].indexOf(id);

  /// Notes where someone is when the page gets another room, with the sections that it had until now.
  void _noteRoom(List<Section> sections) {
    final room = Room.of(context);
    if (room == _room) {
      return;
    }

    if (_scroll.hasClients && sections.isNotEmpty) {
      (_mark ??= _newMark(sections)).isReached = false;
      _endPlacing();
    }
    _room = room;
  }

  _Mark _newMark(List<Section> sections) {
    final hasFinger = Hands.areFingers(context);
    final isAtTop = hasFinger && _scroll.offset == 0;
    // Nothing is highlighted then, so it can be something that is wholly in sight.
    final next = hasFinger && !isAtTop ? _findInSight(sections, isWhole: true) : null;
    if (next != null) {
      final hadRemote = _hasRemote(_nodes[_idIn(sections, _index)]!);
      _use(sections, next);
      if (hadRemote) {
        _nodes[_idIn(sections, next)]!.requestFocus();
      }
    }
    return _Mark(
      id: _idIn(sections, _index),
      section: sections[_index],
      top: isAtTop ? null : _topIn(sections, _index) - _scroll.offset,
      room: _room,
    );
  }

  /// Once the page was laid out with what is marked, it is where it belongs.
  void _endPlacing() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || _findMarked() == null) {
      return;
    }

    _mark!.isReached = true;
    if (_mark!.room == _room) {
      _mark = null;
    }
  });

  bool get _isPlacing => !(_mark?.isReached ?? true);

  /// The section that is marked, or what stands for it in this form of the page. Null while there is neither.
  int? _findMarked() {
    if (_mark case _Mark(:final id, section: Section(:final place), :final line)) {
      final same = _indexOf(id);
      if (same >= 0) {
        return same;
      }

      final heirs = [
        for (final (index, section) in widget.sections.indexed)
          if (place != null && section.place == place) (index: index, line: section.line),
      ];
      return (heirs.where((one) => one.line == null || one.line == line).firstOrNull ?? heirs.firstOrNull)?.index;
    }
    return null;
  }

  /// Where the page belongs in another room, and null once it is there. It stays where it is for as long as what is marked
  /// has not come.
  double? _findPlace() {
    if (!_isPlacing) {
      return null;
    }

    final viewport = _scroll.position.viewportDimension;
    final end = _topOf(widget.sections.length) + _spaceBelow(viewport) - viewport;
    return switch (_findMarked()) {
      null => _scroll.offset,
      final index => _placeMarked(index, viewport: viewport),
    }.clamp(0, max(0, end));
  }

  double _placeMarked(int index, {required double viewport}) {
    final _Mark(:id, :top, :room) = _mark!;
    if (top == null) {
      return 0;
    }

    if (id != _id(index)) {
      return _placeFor(index);
    }

    // All of it, or as much as there is room for.
    final left = viewport - _scroll.lower - _heightIn(widget.sections, index);
    return _topOf(index) - (room == _room ? top : top.clamp(min(0, left), max(0, left)));
  }

  /// Keeps the section in use where it is while others come and go above it.
  void _follow(List<Section> old) {
    final id = _idIn(old, _index);
    final hadRemote = _hasRemote(_nodes[id]!);
    final before = _fixedAbove(old, _index);
    final index = _isPlacing ? _findMarked() ?? -1 : _indexOf(id);
    _use(widget.sections, index < 0 ? _nearest(_index) : index);
    if (_scroll.hasClients && (hadRemote || _scroll.offset > 0)) {
      final offset = _scroll.offset + _fixedAbove(widget.sections, _index) - before;
      _scroll.position.correctPixels(offset < 0 ? 0 : offset);
    }
    if (hadRemote && (index < 0 || _id(index) != id)) {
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
    _mark = null;
    final next = _findInSight(widget.sections);
    if (next == null) {
      return;
    }

    _use(widget.sections, next);
    if (_node.hasFocus) {
      _node.requestFocus();
    }
  }

  /// The section to go on from instead of the one in use when that is out of sight, or not [isWhole]. Null when it can
  /// stay, or there is none.
  int? _findInSight(List<Section> sections, {bool isWhole = false}) {
    final height = _scroll.position.viewportDimension - _scroll.lower;
    final seen = <({int index, bool isWhole})>[];
    var top = -_scroll.offset;
    for (var index = 0; index < sections.length && top < height; index++) {
      final bottom = top + _heightIn(sections, index);
      if (bottom > 0) {
        seen.add((index: index, isWhole: top >= 0 && bottom <= height));
      }
      top = bottom;
    }
    if (seen.any((one) => one.index == _index && (one.isWhole || !isWhole))) {
      return null;
    }

    final open = seen.where((one) => sections[one.index].canFocus);
    return (open.where((one) => one.isWhole).firstOrNull ?? open.firstOrNull)?.index;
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
    _mark = null;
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
    final Section(:height, :isFlowing, :isRow, :builder) = widget.sections[index];
    final content = builder(_nodes[id]!, isAutofocused: widget.isAutofocused && index == _startIndex);
    final child = isRow || Hands.of(context) == null
        ? content
        : KeyedSubtree(key: _contents.putIfAbsent(id, GlobalKey.new), child: content);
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

  int? _findPlaceOf(Key key) {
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
            if (!widget.isLazy) {
              return SingleChildScrollView(
                controller: _scroll,
                padding: padding,
                child: _stack(widget.sections.length),
              );
            }

            // The same list in every form of the page, or it would begin at its top again.
            final first = _countFlowing();
            return CustomScrollView(
              controller: _scroll,
              scrollCacheExtent: _readyAhead,
              semanticChildCount: first == 0 ? widget.sections.length : null,
              slivers: [
                if (first > 0) _Above(child: _stack(first)),
                SliverPadding(
                  padding: padding,
                  sliver: SliverVariedExtentList.builder(
                    itemCount: widget.sections.length - first,
                    itemExtentBuilder: (index, _) => widget.sections.elementAtOrNull(first + index)?.height,
                    findChildIndexCallback: (key) => switch (_findPlaceOf(key)) {
                      final int index when index >= first => index - first,
                      _ => null,
                    },
                    itemBuilder: (context, index) => _section(first + index),
                  ),
                ),
              ],
            );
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
