import 'dart:math';

import 'package:flutter/widgets.dart';

import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../theme.dart';
import 'avatar.dart';
import 'edges.dart';
import 'highlight.dart';
import 'highlight_scroll.dart';
import 'panel.dart';
import 'pressable.dart';
import 'room.dart';
import 'room_text.dart';
import 'row_list.dart';
import 'running_text.dart';
import 'section_column.dart';
import 'sheet.dart';
import 'single_stop.dart';

class Option<T> {
  const Option({required this.value, required this.label, this.detail, this.icon, this.picture});

  final T value;
  final String label;
  final String? detail;
  final IconData? icon;

  /// Shown instead of an icon.
  final Widget? picture;
}

/// Asks for one choice in a panel at the side. Returns null when dismissed.
///
/// Opens with [options] at once. When the full list takes a request, [update] replaces them once it is here.
Future<Option<T>?> showOptions<T>(
  BuildContext context, {
  required String title,
  required List<Option<T>> options,
  Future<List<Option<T>>>? update,
  T? selected,
  double rowHeight = OptionList.defaultRowHeight,
}) => showPanel(
  context,
  title: title,
  builder: (context) => FutureBuilder(
    future: update,
    initialData: options,
    builder: (context, latest) => OptionList(
      options: latest.data ?? options,
      selected: selected,
      isAutofocused: true,
      rowHeight: rowHeight,
      onSelect: (option) => Navigator.of(context).pop(option),
    ),
  ),
);

/// Opens a [Panel] over what is there. The [foot] stays in sight below everything that scrolls. Without [title] it says
/// itself what it is.
Future<T?> showPanel<T>(
  BuildContext context, {
  required String? title,
  required WidgetBuilder builder,
  WidgetBuilder? foot,
}) => Navigator.of(context).push(
  OverRoute(
    (context) => Panel(
      title: title,
      foot: foot == null ? null : Builder(builder: foot),
      child: Builder(builder: builder),
    ),
    from: context,
  ),
);

/// Choices under each other, as one stop for the remote.
class OptionList<T> extends StatefulWidget {
  const OptionList({
    super.key,
    required this.options,
    required this.onSelect,
    this.selected,
    this.ticked = const {},
    this.focusNode,
    this.isAutofocused = false,
    this.rowHeight = defaultRowHeight,
    this.search,
  });

  static const defaultRowHeight = 62.0;

  final List<Option<T>> options;
  final ValueChanged<Option<T>> onSelect;

  /// The one in force. The list starts there.
  final T? selected;

  /// Those in force, where there can be several.
  final Set<T> ticked;
  final FocusNode? focusNode;
  final bool isAutofocused;
  final double rowHeight;

  /// What was typed, where these are what was found. With other words the list begins anew.
  final String? search;

  @override
  State<OptionList<T>> createState() => _OptionListState<T>();
}

class _OptionListState<T> extends State<OptionList<T>> {
  late int _index = _selectedIndex;
  late final _scroll = HighlightScroll(
    _offsetIn,
    extentOf: () => _edges?.last ?? _rowHeight,
    isKept: () => _isStill,
    onHand: Hands.follow(context, _stayInSight),
  );
  bool _hasFocus = false;
  bool _hasMoved = false;
  late double _rowHeight;
  Widget? _head;
  final _headNode = FocusNode(canRequestFocus: false, skipTraversal: true);

  /// Of what the list begins with, once that was laid out.
  double _headHeight = 0;

  /// Whether names go on in another line where they do not fit. Under a finger none runs past, because nothing is
  /// highlighted then, and in a small window or a large size they seldom fit.
  late bool _isWrapping;

  /// Where each row begins then, and where the last one ends. Null while all are equally high.
  List<double>? _edges;

  /// How wide the list was when they were measured, and how high a row at least. A long one is not measured again for each
  /// step of the highlight.
  (double, double)? _measuredFor;

  int get _selectedIndex {
    final index = widget.options.indexWhere((option) => option.value == widget.selected);
    return index < 0 ? 0 : index;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _head = ListHead.of(context);
    _measure();
  }

  void _measure() {
    final growth = RoomText.growthOf(context);
    _rowHeight = widget.rowHeight * growth;
    final isTouched = Hands.canTouch(context);
    _isWrapping = growth > 1 || Room.of(context).isNarrow || isTouched;
    _edges = null;
    _scroll.lower = WithinEdges.lowerOf(context);
  }

  @override
  void didUpdateWidget(OptionList<T> old) {
    super.didUpdateWidget(old);
    _measure();
    if (widget.search != old.search) {
      _hasMoved = false;
      _scroll.beginAnew();
    }
    final before = _index;
    // Someone who has not moved yet is offered the choice in force, or whatever comes first now.
    _index = _hasMoved
        ? followHighlight(
            _index,
            from: [for (final option in old.options) option.label],
            to: [for (final option in widget.options) option.label],
          )
        : _selectedIndex;
    if (_index != before && !_isStill) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scroll.reveal(duration: Duration.zero));
    }
  }

  @override
  void dispose() {
    _headNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _isSelected(T value) => (widget.selected != null && value == widget.selected) || widget.ticked.contains(value);

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _index > 0:
        _highlight(_index - 1);
      case RemoteKey.up when _head != null:
        _scroll.moveBy(-_scroll.destination);
        return false;
      case RemoteKey.down when _index < widget.options.length - 1:
        _highlight(_index + 1);
      case RemoteKey.select when widget.options.isNotEmpty:
        if (!press.isRepeat) {
          widget.onSelect(widget.options[_index]);
        }
      case _:
        return false;
    }
    return true;
  }

  bool _onTab(TabPress press) {
    final next = press.from(_index, count: widget.options.length);
    if (next != null) {
      _highlight(next);
    }
    return next != null;
  }

  void _highlight(int index, {bool isPointed = false}) {
    _hasMoved = true;
    if (isPointed && index == _index) {
      return;
    }

    setState(() => _index = index);
    if (!isPointed) {
      _scroll.reveal();
    }
  }

  bool get _isByHand => (Hands.of(context)?.inUse.value ?? Hand.keys) != Hand.keys;

  /// Whether the list goes to its highlight when that is lit or what is above it grows.
  bool get _followsHighlight => _head != null && !_isByHand;

  /// Whether it stays where it is instead, whatever happens to its rows.
  bool get _isStill => _head != null && _isByHand;

  void _onFocusChange(bool hasFocus) {
    setState(() => _hasFocus = hasFocus);
    if (hasFocus && _followsHighlight) {
      _scroll.reveal();
    }
  }

  void _onHeadHeight(double height) {
    final isOther = height != _headHeight;
    _headHeight = height;
    if (isOther && _hasFocus && _followsHighlight) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scroll.reveal(duration: Duration.zero));
    }
  }

  void _stayInSight() => _highlight(
    min(
      _edges == null ? _scroll.lineInSight(_index, extent: _rowHeight, before: _headHeight) : _rowInSight(_edges!),
      max(0, widget.options.length - 1),
    ),
    isPointed: true,
  );

  /// See [ListScroll.lineInSight].
  int _rowInSight(List<double> edges) {
    final top = min(_scroll.offset - _headHeight, edges.last);
    final bottom = top + _scroll.position.viewportDimension - _scroll.lower;
    final middle = _middleOf(_index);
    if (middle > top && middle < bottom) {
      return _index;
    }

    return middle <= top
        ? edges.indexWhere((edge) => edge >= top)
        : max(0, edges.lastIndexWhere((edge) => edge <= bottom) - 1);
  }

  /// Keeps the highlighted row near the middle. On the first one, all of what is above it is in sight if it can be.
  double _offsetIn(double viewport) => switch (_head) {
    null => _middleOf(_index) - viewport / 2,
    _ when _index == 0 => _hasFocus ? _headHeight + 2 * _middleOf(0) - viewport : 0,
    _ => _headHeight + _middleOf(_index) - viewport / 2,
  };

  double _middleOf(int index) => switch (_edges) {
    null => (index + 0.5) * _rowHeight,
    final edges when index < edges.length - 1 => (edges[index] + edges[index + 1]) / 2,
    _ => 0,
  };

  List<double> _edgesIn(double width, {required double iconWidth}) {
    var edge = 0.0;
    return [
      edge,
      for (final option in widget.options)
        edge += max(
          _rowHeight,
          OptionRow.heightOf(
            option,
            context,
            width: width,
            iconWidth: iconWidth,
            isSelected: _isSelected(option.value),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final iconWidth = widget.options.any((option) => option.picture is Avatar) ? Avatar.inList : OptionRow.iconSize;
    return RemoteArea(
      focusNode: widget.focusNode,
      isAutofocused: widget.isAutofocused,
      onPress: _onPress,
      onTab: _onTab,
      onFocusChange: _onFocusChange,
      child: _isWrapping
          ? LayoutBuilder(
              builder: (_, room) {
                final size = (room.maxWidth, _rowHeight);
                if (_isStill && size != _measuredFor) {
                  // The same names go on in other lines now, and what was in sight would be elsewhere.
                  _scroll.beginAnew();
                }
                if (_edges == null || size != _measuredFor) {
                  _edges = _edgesIn(room.maxWidth, iconWidth: iconWidth);
                  _measuredFor = size;
                }
                return _buildList(iconWidth);
              },
            )
          : _buildList(iconWidth),
    );
  }

  Widget _buildList(double iconWidth) {
    final padding = EdgeInsets.only(bottom: _scroll.lower);
    final extentOf = switch (_edges) {
      null => null,
      final edges => (int index, _) => index < edges.length - 1 ? edges[index + 1] - edges[index] : null,
    };
    Widget buildRow(BuildContext _, int index) => _buildRow(index, iconWidth);
    return switch (_head) {
      null => ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        padding: padding,
        itemExtent: _edges == null ? _rowHeight : null,
        itemExtentBuilder: extentOf,
        itemCount: widget.options.length,
        itemBuilder: buildRow,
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
            padding: padding,
            sliver: SliverVariedExtentList.builder(
              itemExtentBuilder: extentOf ?? (_, _) => _rowHeight,
              itemCount: widget.options.length,
              itemBuilder: buildRow,
            ),
          ),
        ],
      ),
    };
  }

  Widget _buildRow(int index, double iconWidth) => Pressable(
    onHighlight: ({required isPointed}) => _highlight(index, isPointed: isPointed),
    onPress: () => widget.onSelect(widget.options[index]),
    child: OptionRow(
      option: widget.options[index],
      isFocused: _hasFocus && index == _index,
      isSelected: _isSelected(widget.options[index].value),
      iconWidth: iconWidth,
      isWrapping: _isWrapping,
    ),
  );
}

/// One choice in a column with other things. An [OptionList] scrolls by itself, and this goes with all of that. It
/// [isTicked] where it is among several that count.
Section optionSection(
  Option<Object?> option, {
  required Object id,
  bool isTicked = false,
  required VoidCallback onSelect,
}) => Section.flowing(
  id: id,
  isRow: true,
  builder: (node, {required isAutofocused}) => SingleStop(
    focusNode: node,
    isAutofocused: isAutofocused,
    onSelect: onSelect,
    builder: (context, {required isFocused}) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _sectionHeight),
      child: OptionRow(option: option, isFocused: isFocused, isSelected: isTicked, isWrapping: true),
    ),
  ),
);

const _sectionHeight = 56.0;

/// One choice in such a list.
class OptionRow extends StatelessWidget {
  const OptionRow({
    super.key,
    required this.option,
    required this.isFocused,
    required this.isSelected,
    this.iconWidth = iconSize,
    this.isWrapping = false,
  });

  static const iconSize = 24.0;
  static const _margin = EdgeInsets.symmetric(vertical: 2);
  static const inset = 16.0;
  static const _gap = 14.0;

  /// Above and below texts that go on in more lines.
  static const _air = 9.0;

  final Option<Object?> option;
  final bool isFocused;
  final bool isSelected;

  /// As wide as the faces in other rows, so that all labels start in one line.
  final double iconWidth;

  /// Whether what does not fit goes on in another line. Otherwise it ends in dots, and runs past while the remote is on
  /// it.
  final bool isWrapping;

  /// How high a row is that is wrapping, when it is so [width].
  static double heightOf(
    Option<Object?> option,
    BuildContext context, {
    required double width,
    required double iconWidth,
    required bool isSelected,
  }) {
    final hasPicture = option.picture != null || option.icon != null;
    final room = width - 2 * inset - (hasPicture ? iconWidth + _gap : 0) - (isSelected ? _gap + iconSize : 0);
    double height(String text, TextStyle style) =>
        measureText(text, style, context, (text) => text.height, width: max(0, room));
    return height(option.label, TextStyles.label) +
        (option.detail == null ? 0 : height(option.detail!, TextStyles.small)) +
        2 * _air +
        _margin.vertical;
  }

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : (isWrapping && isSelected ? Palette.accent : Palette.text);
    return Semantics(
      button: true,
      selected: isSelected,
      child: Container(
        margin: _margin,
        padding: const EdgeInsets.symmetric(horizontal: inset),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : Palette.clear,
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Row(
          spacing: _gap,
          children: [
            if (option.picture case final Widget picture)
              picture
            else if (option.icon case final IconData icon)
              SizedBox(
                width: iconWidth,
                child: Icon(icon, size: iconSize, color: color),
              ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _line(option.label, TextStyles.label.copyWith(color: color)),
                  if (option.detail case final String detail)
                    _line(
                      detail,
                      TextStyles.small.copyWith(color: isFocused ? Palette.surfaceRaised : Palette.textMuted),
                    ),
                ],
              ),
            ),
            if (isSelected) Icon(AppIcons.check, size: iconSize, color: isFocused ? Palette.onFocus : Palette.accent),
          ],
        ),
      ),
    );
  }

  Widget _line(String text, TextStyle style) =>
      isWrapping ? Text(text, style: style) : TextLine(text, style: style, isFocused: isFocused);
}
