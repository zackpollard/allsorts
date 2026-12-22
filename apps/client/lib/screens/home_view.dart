import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/backdrop.dart';
import '../components/item_card.dart';
import '../components/item_heading.dart';
import '../components/observe.dart';
import '../components/shelf_row.dart';
import '../constants.dart';
import '../scope.dart';
import '../theme.dart';
import 'shelves_view.dart';

const _headingTop = 106.0;
const _headingSpace = 10.0;

/// Where the rows begin. The first one always fits on the screen, with the names under its cards.
double _shelvesTop(BuildContext context) =>
    min(340, MediaQuery.sizeOf(context).height - ShelfRow.heightFor(CardShape.poster));

/// The rows someone chose for their home, with the highlighted item described above them.
class HomeView extends StatefulWidget {
  const HomeView({super.key, required this.views, required this.focusNode});

  final List<BaseItemDto> views;
  final FocusNode focusNode;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  late final Home _home = SessionScope.of(context).home;
  late final Timer _clock;
  final _highlighted = ValueNotifier<BaseItemDto?>(null);

  @override
  void initState() {
    super.initState();
    unawaited(_home.show(widget.views));
    _home.renewProgrammes();
    // What is on now moves on while nobody touches anything.
    _clock = Timer.periodic(programmeTick, (_) => setState(_home.renewProgrammes));
  }

  @override
  void didUpdateWidget(HomeView old) {
    super.didUpdateWidget(old);
    if (old.views != widget.views) {
      unawaited(_home.show(widget.views));
    }
  }

  @override
  void dispose() {
    _clock.cancel();
    _highlighted.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: Observe(
          _home.shelves.visible,
          builder: (context, shelves) => ValueListenableBuilder(
            valueListenable: _highlighted,
            builder: (context, item, _) => _Highlight(item: item ?? shelves?.firstOrNull?.items.value?.firstOrNull),
          ),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        top: _shelvesTop(context),
        bottom: 0,
        child: Observe(
          SessionScope.of(context).profile.showsEpisodePictures,
          builder: (context, showsEpisodes) => ShelvesView(
            shelves: _home.shelves,
            focusNode: widget.focusNode,
            wideArtwork: showsEpisodes ? null : (item) => item.seriesWide,
            onHighlight: (item) => _highlighted.value = item,
          ),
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
