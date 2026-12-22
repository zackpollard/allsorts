import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/backdrop.dart';
import '../components/item_heading.dart';
import '../components/observe.dart';
import '../constants.dart';
import '../scope.dart';
import '../theme.dart';
import 'shelves_view.dart';

/// The rows someone chose for their home, with the highlighted item described above them.
class HomeView extends StatefulWidget {
  const HomeView({super.key, required this.views, required this.focusNode});

  final List<BaseItemDto> views;
  final FocusNode focusNode;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  static const _shelvesTop = 340.0;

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
        top: _shelvesTop,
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
          top: 116,
          width: 660,
          child: ItemHeading(item: item),
        ),
    ],
  );
}
