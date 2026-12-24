import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'button_row.dart';
import 'room.dart';
import 'way_back.dart';

class ViewTab {
  const ViewTab({required this.id, required this.label, required this.builder, this.count = 0});

  /// What a setting remembers the tab by.
  final String id;
  final String label;

  /// See [RowAction.count].
  final int count;

  /// Builds the content. Its first stop for the remote takes [node].
  final Widget Function(FocusNode node) builder;
}

/// The content of a page that can have a row of tabs above it.
class PageNode extends FocusNode {
  FocusNode? _row;

  /// What the page starts with: the row, or else the content.
  FocusNode get top => _row ?? this;
}

/// Views of one library, chosen from a row above them.
class TabbedView extends StatefulWidget {
  const TabbedView({super.key, required this.tabs, this.initialId, this.focusNode});

  final List<ViewTab> tabs;

  /// The tab to start on. The first one when it is not there.
  final String? initialId;

  /// The content. A [PageNode] knows the row as well.
  final FocusNode? focusNode;

  @override
  State<TabbedView> createState() => _TabbedViewState();
}

class _TabbedViewState extends State<TabbedView> {
  final _row = FocusNode();
  final _ownContent = FocusNode();
  late int _index = _indexOf(widget.initialId);
  late int _highlighted = _index;
  Timer? _change;

  FocusNode get _content => widget.focusNode ?? _ownContent;

  int _indexOf(String? id) => max(0, widget.tabs.indexWhere((tab) => tab.id == id));

  @override
  void initState() {
    super.initState();
    if (widget.focusNode case final PageNode page) {
      page._row = _row;
    }
  }

  /// The same tabs can stand in another order on a page with another width.
  @override
  void didUpdateWidget(TabbedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final index = _indexOf(oldWidget.tabs[_index].id);
    if (index != _index) {
      _change?.cancel();
      _index = _highlighted = index;
    }
  }

  @override
  void dispose() {
    // The next page may have put its own there already.
    if (widget.focusNode case final PageNode page when page._row == _row) {
      page._row = null;
    }
    _change?.cancel();
    _row.dispose();
    _ownContent.dispose();
    super.dispose();
  }

  /// Waits for the highlight to rest, so passing over a tab does not load it.
  void _onHighlight(int index) {
    _change?.cancel();
    _highlighted = index;
    _change = Timer(backdropDelay, () => _show(index));
  }

  /// The view that is open already is left alone, because building it again takes a while.
  void _show(int index) {
    if (index != _index) {
      setState(() => _index = index);
    }
  }

  void _open(int index) {
    _change?.cancel();
    _highlighted = index;
    _show(index);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _content.requestFocus())
      // Nothing may have changed that is drawn.
      ..ensureVisualUpdate();
  }

  bool _onRowPress(RemotePress press) {
    if (press.key != RemoteKey.down) {
      return false;
    }

    _open(_highlighted);
    return true;
  }

  bool _onContentPress(RemotePress press) {
    if (press.key != RemoteKey.up) {
      return false;
    }

    _row.requestFocus();
    return true;
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(height: Room.of(context).topBar),
      Padding(
        padding: Room.marginsOf(context, inset: 20),
        child: ButtonRow(
          focusNode: _row,
          isQuiet: true,
          onHighlight: _onHighlight,
          onPress: _onRowPress,
          actions: [
            for (final (index, tab) in widget.tabs.indexed)
              RowAction(label: tab.label, count: tab.count, isOn: index == _index, onSelect: () => _open(index)),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Expanded(
        child: RemoteArea(
          canFocus: false,
          onPress: _onContentPress,
          child: KeyedSubtree(key: ValueKey(widget.tabs[_index].id), child: widget.tabs[_index].builder(_content)),
        ),
      ),
    ],
  );
}

/// A page that has what one of the first screen has, under its [title].
class UnderTitle extends StatelessWidget {
  const UnderTitle(this.title, {super.key, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [child, TitleAbove(title)]);
}

/// The name of a page that has what one of the first screen has: it stands where the places are there.
class TitleAbove extends StatelessWidget {
  const TitleAbove(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final margins = Room.marginsOf(context);
    final room = Room.of(context);
    return PositionedDirectional(
      top: room.isAmple ? 32 : 14,
      start: margins.start + (room.hasLine && ModalRoute.canPopOf(context)! ? BackArrow.sizeIn(context) : 0),
      end: margins.end,
      child: Text(title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}
