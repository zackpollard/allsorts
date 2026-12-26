import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../input/hands.dart';
import '../input/remote.dart';
import '../screens/screen_corner.dart';
import '../theme.dart';
import 'button_row.dart';
import 'option_menu.dart';
import 'room.dart';
import 'row_list.dart';
import 'spoken_heading.dart';
import 'theme_media.dart';
import 'tv_canvas.dart';
import 'whole_words.dart';

/// A long list with what it belongs to beside it. Left and right move between the two. Where the list would get too little
/// room that way, what it belongs to is above it and scrolls away with it, and up and down move between them.
class SplitPage extends StatefulWidget {
  const SplitPage({
    super.key,
    required this.picture,
    required this.pictureSize,
    required this.title,
    required this.facts,
    this.note,
    required this.actions,
    required this.actionsNode,
    required this.rows,
    required this.rowsNode,
    this.instead,
    this.onPlay,
    this.kicker,
    this.theme,
    this.isAutofocused = false,
  });

  final Widget picture;
  final Size pictureSize;

  /// Above the title, such as the series a season is from.
  final String? kicker;
  final String title;
  final String facts;

  /// What is only to be said now and then, below the facts.
  final String? note;
  final List<RowAction> actions;
  final FocusNode actionsNode;

  /// For the play key on the actions. The rows have their own. Returns whether it was used.
  final bool Function()? onPlay;

  /// The list, which is a [RowList].
  final WidgetBuilder rows;
  final FocusNode rowsNode;

  /// Takes the place of the list while there is none: that it is on its way, empty, or did not come.
  final Widget? instead;

  /// Whose song or video goes with the page.
  final BaseItemDto? theme;

  /// Whether the remote starts on the actions. Above the list it always does.
  final bool isAutofocused;

  @override
  State<SplitPage> createState() => _SplitPageState();
}

class _SplitPageState extends State<SplitPage> {
  static const _sideWidth = 360.0;

  /// The most of a narrow page that this takes.
  static const _sideShare = 0.4;

  /// Of the picture, however low the page is.
  static const _leastShare = 0.5;

  /// What the list has to get for the rest to be beside it.
  static const _leastList = 700.0;

  /// On a page that is wide and lower than this, too little of the list would be left below the rest. A TV with
  /// everything larger is such a page.
  static const _leastHeight = 600.0;

  /// Rows are lit up a little further than their pictures go.
  static const _rowInset = 12.0;

  final _head = GlobalKey();

  /// Where the page was while the rest was above the list. Null once someone has gone on in the list beside it.
  double? _offset = 0;

  double get _side => Room.marginsOf(context).start + min(_sideWidth, MediaQuery.sizeOf(context).width * _sideShare);

  bool get _isBeside {
    final Size(:width, :height) = MediaQuery.sizeOf(context);
    return width - _side >= _leastList || Room.of(context).isAmple && height < _leastHeight;
  }

  @override
  void didUpdateWidget(SplitPage old) {
    super.didUpdateWidget(old);
    if (old.instead != null && widget.instead == null && widget.rowsNode.hasFocus && !_isBeside) {
      // They were not there yet when the page opened.
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? widget.actionsNode.requestFocus() : null);
    }
  }

  bool _onPress(RemotePress press) {
    final isBeside = _isBeside;
    switch (press.key) {
      case RemoteKey.left when isBeside && widget.rowsNode.hasFocus:
      case RemoteKey.up when !isBeside && widget.rowsNode.hasFocus && widget.actions.isNotEmpty:
        widget.actionsNode.requestFocus();
      case RemoteKey.right when isBeside && widget.actionsNode.hasFocus && widget.rowsNode.context != null:
      case RemoteKey.down when !isBeside && widget.actionsNode.hasFocus && widget.rowsNode.context != null:
        widget.rowsNode.requestFocus();
      case RemoteKey.play || RemoteKey.playPause when widget.actionsNode.hasFocus && !press.isRepeat:
        return widget.onPlay?.call() ?? false;
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: Palette.background),
      if (widget.theme case final BaseItemDto theme) ...[
        ThemeMedia(item: theme),
        // The rows are to be read, whatever moves behind them.
        const ColoredBox(color: Palette.scrim),
      ],
      RemoteArea(canFocus: false, onPress: _onPress, child: _isBeside ? _buildBeside() : _buildAbove()),
    ],
  );

  Widget _buildBeside() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: _side,
        padding: EdgeInsetsDirectional.only(
          start: Room.marginsOf(context, inset: 16).start,
          top: Room.of(context).titleTop,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, bottom: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildPicture(max(_leastShare, 1 - TvCanvas.missingHeight(context) / 2 / widget.pictureSize.height)),
                  const SizedBox(height: 16),
                  _buildWords(
                    Text(widget.title, style: TextStyles.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ),
            ),
            Expanded(
              child: OptionList(
                focusNode: widget.actionsNode,
                isAutofocused: widget.isAutofocused,
                onSelect: (option) => option.value.onSelect(),
                options: [
                  for (final action in widget.actions) Option(value: action, label: action.label, icon: action.icon),
                ],
              ),
            ),
          ],
        ),
      ),
      Expanded(
        child: Padding(
          padding: Room.marginsOf(context).copyWith(start: 30),
          child: Column(
            children: [
              const CornerSpace.above(),
              Expanded(child: widget.instead ?? _buildRows(onScroll: (_) => _offset = null)),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _buildAbove() {
    final head = KeyedSubtree(key: _head, child: _buildHead());
    return Padding(
      padding: Room.marginsOf(context, inset: _rowInset),
      child: ListHead(
        head: head,
        // Keys that are on the actions have them in sight.
        start: widget.actionsNode.hasFocus && !Hands.areFingers(context) ? 0 : _offset,
        child: switch (widget.instead) {
          null => _buildRows(onScroll: (offset) => _offset = offset),
          final instead => UnderListHead(child: instead),
        },
      ),
    );
  }

  /// [onScroll] is told where the list is each time that someone moves it.
  Widget _buildRows({required ValueChanged<double> onScroll}) => NotificationListener<ScrollUpdateNotification>(
    onNotification: (scroll) {
      if (scroll.depth == 0) {
        onScroll(scroll.metrics.pixels);
      }
      return false;
    },
    child: Builder(builder: widget.rows),
  );

  Widget _buildHead() {
    final room = Room.of(context);
    final actions = widget.actions.isEmpty
        ? null
        : ButtonRow(kind: RowKind.actions, focusNode: widget.actionsNode, isAutofocused: true, actions: widget.actions);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const CornerSpace.above(),
        Padding(
          padding: EdgeInsets.fromLTRB(_rowInset, room.titleTop, _rowInset, 20),
          child: SplitHead(
            picture: (widest) => _buildPicture(min(1, widest / widget.pictureSize.width)),
            words: _buildWords(WholeWords(widget.title, style: TextStyles.title, maxLines: 3)),
            actions: actions,
          ),
        ),
      ],
    );
  }

  Widget _buildPicture(double share) => ClipRRect(
    borderRadius: BorderRadius.circular(Sizes.radius),
    child: SizedBox.fromSize(size: widget.pictureSize * share, child: widget.picture),
  );

  Widget _buildWords(Widget title) => SpokenHeading(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.kicker case final String kicker)
          Text(kicker, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
        title,
        if (widget.facts.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(widget.facts, style: TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
        if (widget.note case final String note) Text(note, style: TextStyles.small),
      ],
    ),
  );
}

/// What a list belongs to, above it: its picture and the words about it beside each other, with what can be done below the
/// words, or below both on a narrow page.
class SplitHead extends StatelessWidget {
  const SplitHead({super.key, required this.picture, required this.words, this.actions});

  /// The most of the width that the picture takes.
  static const _pictureShare = 0.4;

  /// Draws it no wider than it is told.
  final Widget Function(double widest) picture;
  final Widget words;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final isNarrow = Room.of(context).isNarrow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => Row(
            spacing: isNarrow ? 16 : 28,
            children: [
              picture(constraints.maxWidth * _pictureShare),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 18,
                  children: [words, if (!isNarrow) ?actions],
                ),
              ),
            ],
          ),
        ),
        if (isNarrow) ?actions,
      ],
    );
  }
}
