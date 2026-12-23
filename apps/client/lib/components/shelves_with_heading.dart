import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../screens/shelves_view.dart';
import '../theme.dart';
import 'backdrop.dart';
import 'item_card.dart';
import 'item_heading.dart';
import 'observe.dart';
import 'shelf_row.dart';

const _headingTop = 106.0;
const _headingSpace = 10.0;

/// Where the rows begin. The first one always fits on the screen, with the names under its cards.
double _shelvesTop(BuildContext context) =>
    min(340, MediaQuery.sizeOf(context).height - ShelfRow.heightFor(CardShape.poster));

/// Rows with the highlighted item described above them.
class ShelvesWithHeading extends StatefulWidget {
  const ShelvesWithHeading({
    super.key,
    required this.shelves,
    required this.focusNode,
    this.wideArtwork,
    this.emptyMessage,
    this.isLazy = false,
  });

  final Shelves shelves;
  final FocusNode focusNode;

  /// Picks another picture for wide cards.
  final ArtworkPicker? wideArtwork;

  /// See [ShelvesView.emptyMessage].
  final String? emptyMessage;

  /// See [ShelvesView.isLazy].
  final bool isLazy;

  @override
  State<ShelvesWithHeading> createState() => _ShelvesWithHeadingState();
}

class _ShelvesWithHeadingState extends State<ShelvesWithHeading> {
  final _highlighted = ValueNotifier<BaseItemDto?>(null);

  @override
  void dispose() {
    _highlighted.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: Observe(
          widget.shelves.visible,
          builder: (context, shelves) => ValueListenableBuilder(
            valueListenable: _highlighted,
            builder: (context, item, _) => switch (shelves?.firstOrNull) {
              final Shelf first when item == null => Observe(
                first.items,
                builder: (context, items) => _Highlight(item: items?.firstOrNull),
              ),
              _ => _Highlight(item: item),
            },
          ),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        top: _shelvesTop(context),
        bottom: 0,
        child: ShelvesView(
          shelves: widget.shelves,
          focusNode: widget.focusNode,
          wideArtwork: widget.wideArtwork,
          emptyMessage: widget.emptyMessage,
          isLazy: widget.isLazy,
          onHighlight: (item) => _highlighted.value = item,
        ),
      ),
    ],
  );
}

class _Highlight extends StatelessWidget {
  const _Highlight({required this.item});

  final BaseItemDto? item;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: Backdrop(artwork: item?.backdrop ?? item?.wide)),
      if (item case final BaseItemDto item)
        PositionedDirectional(
          start: Sizes.gutter,
          top: _headingTop,
          width: 660,
          height: _shelvesTop(context) - _headingTop - _headingSpace,
          child: ItemHeading(item: item),
        ),
    ],
  );
}
