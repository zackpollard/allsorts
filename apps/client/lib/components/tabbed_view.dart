import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'button_row.dart';
import 'room.dart';
import 'way_back.dart';
import 'whole_view.dart';

class ViewTab {
  const ViewTab({required this.id, required this.label, required this.builder, this.count = 0, this.hasTools = false});

  /// What a setting remembers the tab by.
  final String id;
  final String label;

  /// See [RowAction.count].
  final int count;

  /// Whether the view begins with a [ToolLine], which has room for the tabs where a page is low.
  final bool hasTools;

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

  /// Some views have the tabs in their own line.
  final _rowKey = GlobalKey();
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
    if (press.key != RemoteKey.up || _row.hasFocus) {
      return false;
    }

    _row.requestFocus();
    return true;
  }

  Widget _buildRow() => ButtonRow(
    key: _rowKey,
    focusNode: _row,
    isQuiet: true,
    onHighlight: _onHighlight,
    onPress: _onRowPress,
    actions: [
      for (final (index, tab) in widget.tabs.indexed)
        RowAction(label: tab.label, count: tab.count, isOn: index == _index, onSelect: () => _open(index)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final tab = widget.tabs[_index];
    final isShared = room.isLow && tab.hasTools;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: room.topBar),
        if (!isShared) ...[
          Padding(
            padding: Room.marginsOf(context, inset: _inset),
            child: _buildRow(),
          ),
          const SizedBox(height: 14),
        ],
        Expanded(
          child: RemoteArea(
            canFocus: false,
            onPress: _onContentPress,
            child: _SharedLine(
              tabs: isShared ? _buildRow() : null,
              direction: Directionality.of(context),
              child: WholeView(key: ValueKey(tab.id), child: tab.builder(_content)),
            ),
          ),
        ),
      ],
    );
  }
}

/// How much further than its words a tab goes, on either side.
const _inset = 20.0;

/// Brings the tabs above a view into the line of its tools. It is there without them too, so that a view stays as it is
/// when a phone is turned.
class _SharedLine extends InheritedWidget {
  const _SharedLine({required this.tabs, required this.direction, required super.child});

  final Widget? tabs;

  /// The view can have another one, such as a guide.
  final TextDirection direction;

  static _SharedLine? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType();

  @override
  bool updateShouldNotify(_SharedLine old) => old.tabs != tabs || old.direction != direction;
}

/// The tools of a view, above everything in it. On a page that is low they are at the end of the line with the tabs, or
/// hardly anything would be left for what they are for.
class ToolLine extends StatelessWidget {
  const ToolLine({super.key, required this.child});

  /// The tabs scroll. The tools do not, and their words give way.
  static const _mostOfLine = 0.6;

  /// A [ButtonRow].
  final Widget child;

  /// Whether the tabs are in there too.
  static bool isShared(BuildContext context) => _SharedLine.of(context)?.tabs != null;

  @override
  Widget build(BuildContext context) => switch (_SharedLine.of(context)) {
    null || _SharedLine(tabs: null) => Padding(padding: Room.marginsOf(context), child: child),
    _SharedLine(:final tabs?, :final direction) => Directionality(
      textDirection: direction,
      child: Builder(builder: (context) => _buildShared(context, tabs)),
    ),
  };

  Widget _buildShared(BuildContext context, Widget tabs) => Padding(
    padding: Room.marginsOf(context).copyWith(start: Room.marginsOf(context, inset: _inset).start),
    child: LayoutBuilder(
      builder: (context, room) => Row(
        spacing: 14,
        children: [
          Expanded(child: tabs),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room.maxWidth * _mostOfLine),
            child: child,
          ),
        ],
      ),
    ),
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
