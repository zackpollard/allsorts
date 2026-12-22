import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/observe.dart';
import '../components/shelves_with_heading.dart';
import '../constants.dart';
import '../scope.dart';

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

  @override
  void initState() {
    super.initState();
    unawaited(_home.show(widget.views));
    _home.renew();
    // What is on now moves on while nobody touches anything.
    _clock = Timer.periodic(programmeTick, (_) => setState(_home.renew));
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Observe(
    SessionScope.of(context).profile.showsEpisodePictures,
    builder: (context, showsEpisodes) => ShelvesWithHeading(
      shelves: _home.shelves,
      focusNode: widget.focusNode,
      wideArtwork: showsEpisodes ? null : (item) => item.seriesWide,
    ),
  );
}
