import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/row_list.dart';
import '../../components/split_page.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import 'about_page.dart';
import 'season_episodes.dart';

/// All episodes of one season with what they are about, starting at the one to watch.
class SeasonScreen extends StatelessWidget {
  const SeasonScreen({super.key, required this.seasonId});

  final String seasonId;

  @override
  Widget build(BuildContext context) {
    final library = SessionScope.of(context).library;
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        reloadOn: library.revision,
        load: () async {
          final season = await library.getItem(seasonId);
          return (season, await library.getEpisodes(seriesId: season.seriesId!, seasonId: seasonId));
        },
        builder: (context, loaded) => _SeasonView(season: loaded.$1, episodes: loaded.$2),
      ),
    );
  }
}

class _SeasonView extends StatefulWidget {
  const _SeasonView({required this.season, required this.episodes});

  final BaseItemDto season;
  final List<BaseItemDto> episodes;

  @override
  State<_SeasonView> createState() => _SeasonViewState();
}

class _SeasonViewState extends State<_SeasonView> {
  static const _picture = Size(178, 100);

  final _actionsNode = FocusNode();
  final _rowsNode = FocusNode();
  late final void Function() _stop;
  late int _index = _firstUnwatched;

  int get _firstUnwatched {
    final index = widget.episodes.indexWhere((episode) => !episode.isPlayed && !episode.isMissing);
    return index < 0 ? 0 : index;
  }

  @override
  void initState() {
    super.initState();
    _stop = SessionScope.of(context).player.lastPlayed.listen(_onPlayed);
  }

  void _onPlayed(LastPlayed? last) => setState(() => _index = last?.placeIn(widget.episodes) ?? _index);

  @override
  void didUpdateWidget(_SeasonView old) {
    super.didUpdateWidget(old);
    final current = old.episodes.elementAtOrNull(_index)?.id;
    final moved = widget.episodes.indexWhere((episode) => episode.id == current);
    _index = moved < 0 ? _index.clamp(0, widget.episodes.isEmpty ? 0 : widget.episodes.length - 1) : moved;
  }

  @override
  void dispose() {
    _stop();
    _actionsNode.dispose();
    _rowsNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final season = widget.season;
    return SplitPage(
      picture: ArtworkImage(artwork: season.poster, width: Sizes.poster.width, icon: AppIcons.series),
      pictureSize: Sizes.poster,
      kicker: season.seriesName,
      title: season.name ?? '',
      facts: [?season.productionYear?.toString(), plural('episode_count', widget.episodes.length)].join(' · '),
      theme: season,
      actions: _actions(season),
      actionsNode: _actionsNode,
      onPlay: () => playWithKey(context, season),
      rowsNode: _rowsNode,
      isAutofocused: widget.episodes.isEmpty,
      rows: widget.episodes.isEmpty
          ? Center(child: Text(t('library_empty'), style: TextStyles.heading))
          : RowList(
              count: widget.episodes.length,
              index: _index,
              extent: _picture.height + 34,
              focusNode: _rowsNode,
              isAutofocused: true,
              onMove: (index) => setState(() => _index = index),
              onSelect: (index) => openItem(context, widget.episodes[index]),
              onHold: (index) => unawaited(showItemMenu(context, widget.episodes[index])),
              onPlay: (index) => playWithKey(context, widget.episodes[index]),
              builder: (context, index, {required isFocused}) => _row(widget.episodes[index], isFocused: isFocused),
            ),
    );
  }

  List<RowAction> _actions(BaseItemDto season) {
    final played = playedAction(context, season);
    return [
      if (widget.episodes.any((episode) => canPlayItem(context, episode))) ...[
        RowAction(label: t('play'), icon: AppIcons.play, onSelect: () => unawaited(playItem(context, season))),
        RowAction(label: t('shuffle'), icon: AppIcons.shuffle, onSelect: () => unawaited(shuffleItem(context, season))),
      ],
      RowAction(label: played.label, icon: played.icon, onSelect: played.onSelect),
      if (season.overview?.isNotEmpty ?? false)
        RowAction(label: t('about_more'), icon: AppIcons.info, onSelect: () => openAbout(context, season)),
      ?moreAction(context, season, special: [favoriteAction(context, season)]),
    ];
  }

  Widget _row(BaseItemDto episode, {required bool isFocused}) {
    final rating = episode.communityRating ?? 0;
    return PictureRow(
      pictureSize: _picture,
      picture: ItemPicture(item: episode, artwork: episode.wide, width: _picture.width),
      title: [?episode.indexNumber?.toString(), ?episode.name].join('. '),
      detail: [
        if (episode.isMissing)
          describeAbsence(episode, ServicesScope.of(context).now())
        else ...[
          if (episode.runtime case final Duration runtime) formatRuntime(runtime),
          if (episode.premiereDate case final DateTime date) formatDate(date),
          if (rating > 0) t('rating', {'rating': formatNumber(rating, decimals: 1)}),
        ],
      ].join(' · '),
      text: episode.overview,
      isFocused: isFocused,
    );
  }
}
