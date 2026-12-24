import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../input/hands.dart';
import '../screens/shelves_view.dart';
import 'backdrop.dart';
import 'item_card.dart';
import 'item_heading.dart';
import 'observe.dart';
import 'room.dart';
import 'room_text.dart';
import 'shelf_row.dart';

const _headingSpace = 10.0;

/// A title, what kind of thing it is and the facts.
const _leastHeading = 112.0;

double _headingTop(BuildContext context) => Room.of(context).topBar + 14;

/// Where the rows begin. The first one always fits on the screen, with the names under its cards. On a low page they
/// take the place of the heading.
double _shelvesTop(BuildContext context) {
  final headingTop = _headingTop(context);
  final top = min(340.0, MediaQuery.sizeOf(context).height - ShelfRow.heightFor(context, CardShape.poster));
  final hasHeading = top - headingTop - _headingSpace >= _leastHeading * RoomText.growthOf(context);
  return hasHeading ? top : headingTop;
}

/// Rows with the highlighted item described above them, or the first one where fingers highlight nothing. Only those near
/// the screen are built.
class ShelvesWithHeading extends StatefulWidget {
  const ShelvesWithHeading({
    super.key,
    required this.shelves,
    required this.focusNode,
    this.wideArtwork,
    this.emptyMessage,
  });

  final Shelves shelves;
  final FocusNode focusNode;

  /// Picks another picture for wide cards.
  final ArtworkPicker? wideArtwork;

  /// See [ShelvesView.emptyMessage].
  final String? emptyMessage;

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
              final Shelf first when item == null || Hands.areFingers(context) => Observe(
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
          isLazy: true,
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
  Widget build(BuildContext context) {
    final margins = Room.marginsOf(context);
    return Stack(
      children: [
        Positioned.fill(child: Backdrop(artwork: item?.backdrop ?? item?.wide)),
        if (item case final BaseItemDto item when _shelvesTop(context) > _headingTop(context))
          PositionedDirectional(
            start: margins.start,
            top: _headingTop(context),
            width: min(660, MediaQuery.sizeOf(context).width - margins.horizontal),
            height: _shelvesTop(context) - _headingTop(context) - _headingSpace,
            child: ItemHeading(item: item),
          ),
      ],
    );
  }
}
