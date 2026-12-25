import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../item_menu.dart';
import '../play_item.dart';

/// The episodes of one season in a row, starting at the one to watch.
class SeasonEpisodes extends StatelessWidget {
  const SeasonEpisodes({
    super.key,
    required this.seriesId,
    required this.seasonId,
    required this.currentId,
    required this.lastPlayed,
    required this.pageId,
    required this.place,
    required this.focusNode,
    required this.onSelect,
  });

  static double heightOf(BuildContext context) => ShelfRow.heightFor(context, CardShape.wide);

  final String seriesId;
  final String seasonId;
  final String? currentId;

  /// What was played while the page was open. The highlight goes to what comes next.
  final LastPlayed? lastPlayed;

  /// What the page around it is about.
  final String? pageId;

  /// The episode someone is at, also in the other form of the page. Until then it is the one to watch.
  final RowPlace place;
  final FocusNode focusNode;
  final ValueChanged<BaseItemDto> onSelect;

  @override
  Widget build(BuildContext context) {
    final library = SessionScope.of(context).library;
    return LoadView(
      load: () => library.getEpisodes(seriesId: seriesId, seasonId: seasonId),
      reloadOn: library.revision,
      update: (episodes) => [...episodes.map(library.change.applyTo)],
      focusNode: focusNode,
      // The remote can go there already, and is on the right one when they come.
      placeholder: _row(context, null),
      builder: _row,
    );
  }

  Widget _row(BuildContext context, List<BaseItemDto>? episodes) {
    final now = ServicesScope.of(context).now();
    return ShelfRow(
      title: t('episodes'),
      items: episodes,
      shape: CardShape.wide,
      caption: (episode) => captionEpisode(episode, now),
      focusNode: focusNode,
      initialIndex: switch ((episodes, place.line)) {
        (null, _) => 0,
        (_, final int line) => line,
        (final episodes?, null) => findCurrent(episodes, currentId: currentId, lastPlayed: lastPlayed),
      },
      restartOn: lastPlayed,
      onHighlight: (episode) => place.line = episodes?.indexOf(episode),
      onSelect: onSelect,
      onPlay: (item) => playWithKey(context, item),
      playerOf: (item) => pressToPlay(context, item),
      onHold: (item) => unawaited(showItemMenu(context, item, pageId: pageId)),
    );
  }
}

/// Which of [episodes] someone means to watch: what comes after the one that was [lastPlayed] here, or else the one with
/// [currentId]. The first one when that is in another season.
int findCurrent(List<BaseItemDto> episodes, {required String? currentId, required LastPlayed? lastPlayed}) =>
    max(0, lastPlayed?.placeIn(episodes) ?? episodes.indexWhere((episode) => episode.id == currentId));

/// Like any episode of its series, or when it comes out if there is nothing to watch yet.
Caption captionEpisode(BaseItemDto episode, DateTime now) => episode.isMissing
    ? (title: episode.name ?? '', detail: [?episode.episodeCode, describeAbsence(episode, now)].join(' · '))
    : captionInSeries(episode);

String describeAbsence(BaseItemDto episode, DateTime now) =>
    episode.isUnaired(now) ? t('airs_on', {'date': formatDate(episode.premiereDate!)}) : t('not_on_server');
