import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../theme.dart';
import 'avatar.dart';
import 'edges.dart';
import 'highlight.dart';
import 'highlight_scroll.dart';
import 'pressable.dart';
import 'way_back.dart';
import 'room_text.dart';
import 'running_text.dart';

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

const panelWidth = 460.0;

/// Slides a panel in from the side, over what is there. It fades in for whoever wants less movement on this device.
/// Without [title] it says itself what it is.
Future<T?> showPanel<T>(BuildContext context, {required String? title, required WidgetBuilder builder}) =>
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        transitionDuration: routeDuration,
        reverseTransitionDuration: routeDuration,
        transitionsBuilder: (context, animation, _, child) => MediaQuery.reduceMotionOf(context)
            ? FadeTransition(opacity: animation, child: child)
            : SlideTransition(
                textDirection: Directionality.of(context),
                position: Tween(
                  begin: const Offset(1, 0),
                  end: Offset.zero,
                ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
                child: child,
              ),
        pageBuilder: (context, _, _) => Beside(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Container(
              width: panelWidth + WithinEdges.of(context).end,
              height: double.infinity,
              color: Palette.surface,
              child: WithinEdges(
                reachesStart: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 44, 24, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(start: 16, bottom: 18),
                          child: Text(title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      Expanded(child: builder(context)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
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

  @override
  State<OptionList<T>> createState() => _OptionListState<T>();
}

class _OptionListState<T> extends State<OptionList<T>> {
  late int _index = _selectedIndex;
  late final _scroll = HighlightScroll(
    _offsetIn,
    extentOf: () => _rowHeight,
    onHand: Hands.follow(context, _stayInSight),
  );
  bool _hasFocus = false;
  bool _hasMoved = false;
  late double _rowHeight;

  int get _selectedIndex {
    final index = widget.options.indexWhere((option) => option.value == widget.selected);
    return index < 0 ? 0 : index;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measure();
  }

  void _measure() {
    _rowHeight = widget.rowHeight * RoomText.growthOf(context);
    _scroll.lower = WithinEdges.lowerOf(context);
  }

  @override
  void didUpdateWidget(OptionList<T> old) {
    super.didUpdateWidget(old);
    _measure();
    final before = _index;
    // Someone who has not moved yet is offered the choice in force, or whatever comes first now.
    _index = _hasMoved
        ? followHighlight(
            _index,
            from: [for (final option in old.options) option.label],
            to: [for (final option in widget.options) option.label],
          )
        : _selectedIndex;
    if (_index != before) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scroll.reveal(duration: Duration.zero));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _isSelected(T value) => (widget.selected != null && value == widget.selected) || widget.ticked.contains(value);

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _index > 0:
        _highlight(_index - 1);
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

  void _stayInSight() => _highlight(
    min(_scroll.lineInSight(_index, extent: _rowHeight), max(0, widget.options.length - 1)),
    isPointed: true,
  );

  /// Keeps the highlighted row near the middle.
  double _offsetIn(double viewport) => (_index + 0.5) * _rowHeight - viewport / 2;

  @override
  Widget build(BuildContext context) {
    final hasFaces = widget.options.any((option) => option.picture is Avatar);
    return RemoteArea(
      focusNode: widget.focusNode,
      isAutofocused: widget.isAutofocused,
      onPress: _onPress,
      onTab: _onTab,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        padding: EdgeInsets.only(bottom: _scroll.lower),
        itemExtent: _rowHeight,
        itemCount: widget.options.length,
        itemBuilder: (context, index) => Pressable(
          onHighlight: ({required isPointed}) => _highlight(index, isPointed: isPointed),
          onPress: () => widget.onSelect(widget.options[index]),
          child: OptionRow(
            option: widget.options[index],
            isFocused: _hasFocus && index == _index,
            isSelected: _isSelected(widget.options[index].value),
            iconWidth: hasFaces ? Avatar.inList : OptionRow.iconSize,
          ),
        ),
      ),
    );
  }
}

/// One choice in such a list.
class OptionRow extends StatelessWidget {
  const OptionRow({
    super.key,
    required this.option,
    required this.isFocused,
    required this.isSelected,
    this.iconWidth = iconSize,
  });

  static const iconSize = 24.0;

  final Option<Object?> option;
  final bool isFocused;
  final bool isSelected;

  /// As wide as the faces in other rows, so that all labels start in one line.
  final double iconWidth;

  @override
  Widget build(BuildContext context) {
    final color = isFocused ? Palette.onFocus : Palette.text;
    return Semantics(
      button: true,
      selected: isSelected,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : Palette.clear,
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Row(
          spacing: 14,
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
                  TextLine(
                    option.label,
                    style: TextStyles.label.copyWith(color: color),
                    isFocused: isFocused,
                  ),
                  if (option.detail case final String detail)
                    TextLine(
                      detail,
                      style: TextStyles.small.copyWith(color: isFocused ? Palette.surfaceRaised : Palette.textMuted),
                      isFocused: isFocused,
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
}
