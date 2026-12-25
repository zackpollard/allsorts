import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/backdrop.dart';
import '../components/item_card.dart';
import '../components/kept_page.dart';
import '../components/observe.dart';
import '../components/room.dart';
import '../components/section_column.dart';
import '../components/shelves_with_heading.dart';
import '../components/under_top.dart';
import '../constants.dart';
import '../scope.dart';
import 'home_head.dart';
import 'shelves_view.dart';

/// The rows someone chose for their home, and above them what they most likely go on with, or the highlighted item.
class HomeView extends StatefulWidget {
  const HomeView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  /// Above the rows of a page that has no room for more than them.
  static const _topOfRows = 16.0;

  late final Home _home = SessionScope.of(context).home;
  late final Timer _clock;

  /// How far the one list has scrolled.
  final _scrolled = ValueNotifier(0.0);

  @override
  void initState() {
    super.initState();
    _home.renew();
    // What is on now moves on while nobody touches anything. Under another page too, so that it is right after that.
    _clock = Timer.periodic(programmeTick, (_) => KeptPage.whenShown(context, _home.renew));
  }

  @override
  void dispose() {
    _clock.cancel();
    _scrolled.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Room(:isTight, :isLow) = Room.of(context);
    final platform = ServicesScope.of(context).platform;
    return Observe(
      SessionScope.of(context).profile.showsEpisodePictures,
      builder: (context, showsEpisodes) {
        final ArtworkPicker? wideArtwork = showsEpisodes ? null : (item) => item.seriesWide;
        return platform.isNear && (isTight || platform.atHand.value.touch)
            ? _buildList(hasHead: !isLow, wideArtwork: wideArtwork)
            : ShelvesWithHeading(shelves: _home.shelves, focusNode: widget.focusNode, wideArtwork: wideArtwork);
      },
    );
  }

  /// One list, which a finger can take anywhere, and where nothing hangs on what is highlighted. The picture goes up with it.
  Widget _buildList({required bool hasHead, required ArtworkPicker? wideArtwork}) {
    final Shelves(:lead, :visible) = _home.shelves;
    return ObserveAll(
      [lead, visible],
      builder: (context) {
        final shown = hasHead ? lead.value : (shelf: null, item: null);
        final hasRows = visible.value?.isNotEmpty ?? false;
        final page = Stack(
          fit: StackFit.expand,
          children: [
            if (hasHead) Backdrop(artwork: shown?.item?.backdrop ?? shown?.item?.wide, isAtOnce: true),
            ShelvesView(
              shelves: _home.shelves,
              focusNode: widget.focusNode,
              wideArtwork: wideArtwork,
              isLazy: true,
              lead: shown,
              // The rows stop below the places, which stand over the page where they are in no bar.
              peek: Room.of(context).isTight ? 0 : Room.of(context).headTop,
              above: [
                if (hasRows)
                  shown == null || shown.item != null
                      ? Section.flowing(
                          id: 'head',
                          canFocus: shown != null,
                          builder: (node, {required isAutofocused}) =>
                              HomeHead(item: shown?.item, focusNode: node, isAutofocused: isAutofocused),
                        )
                      // As high as what is in it as well, so that it is the same list when the page is turned.
                      : Section.flowing(
                          id: 'top',
                          canFocus: false,
                          builder: (_, {required isAutofocused}) => SizedBox(
                            height: Room.of(context).isTight ? _topOfRows : Room.of(context).topBar + _topOfRows,
                          ),
                        ),
              ],
            ),
          ],
        );
        return UnderTop(
          onScroll: (length) => _scrolled.value = length,
          child: PageScroll(length: _scrolled, child: page),
        );
      },
    );
  }
}
