import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/load_view.dart';
import '../../components/quiet_panel.dart';
import '../../components/room.dart';
import '../../components/row_list.dart';
import '../../components/split_page.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../downloads/here_sign.dart';
import '../item_menu.dart';
import '../open_item.dart';
import '../play_item.dart';
import 'about_page.dart';
import 'episode_row.dart';

/// All episodes of one season with what they are about, starting at the one to watch.
class SeasonScreen extends StatelessWidget {
  const SeasonScreen({super.key, required this.card});

  /// What is known about it already, which may be little more than its id.
  final BaseItemDto card;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    BaseItemDto update(BaseItemDto item) => session.library.change.applyTo(item);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        reloadOn: session.library.revision,
        load: () => session.details.loadSeason(card),
        update: (loaded) => (season: update(loaded.season), episodes: [...loaded.episodes.map(update)]),
        placeholder: _SeasonView(key: const ValueKey('card'), season: card),
        // Another one, so that the remote starts at the right place in it.
        builder: (context, loaded) => _SeasonView(season: loaded.season, episodes: loaded.episodes),
      ),
    );
  }
}

class _SeasonView extends StatefulWidget {
  const _SeasonView({super.key, required this.season, this.episodes});

  final BaseItemDto season;

  /// Null while [season] is only what a card knows.
  final List<BaseItemDto>? episodes;

  @override
  State<_SeasonView> createState() => _SeasonViewState();
}

class _SeasonViewState extends State<_SeasonView> with FollowsDownloads {
  final _actionsNode = FocusNode();
  final _rowsNode = FocusNode();
  late final void Function() _stop;
  late int _index = _firstUnwatched;

  bool get _isWaiting => widget.episodes == null;

  @override
  BaseItemDto get followed => widget.season;

  List<BaseItemDto> get _episodes => widget.episodes ?? const [];

  int get _firstUnwatched {
    final index = _episodes.indexWhere((episode) => !episode.isPlayed && !episode.isMissing);
    return index < 0 ? 0 : index;
  }

  @override
  void initState() {
    super.initState();
    _stop = SessionScope.of(context).player.lastPlayed.listen(_onPlayed);
  }

  void _onPlayed(LastPlayed? last) => setState(() => _index = last?.placeIn(_episodes) ?? _index);

  @override
  void didUpdateWidget(_SeasonView old) {
    super.didUpdateWidget(old);
    final current = old.episodes?.elementAtOrNull(_index)?.id;
    final moved = _episodes.indexWhere((episode) => episode.id == current);
    _index = moved < 0 ? _index.clamp(0, _episodes.isEmpty ? 0 : _episodes.length - 1) : moved;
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
    final picture = Room.of(context).poster;
    return SplitPage(
      picture: ArtworkImage(artwork: season.poster, width: picture.width, icon: AppIcons.series),
      pictureSize: picture,
      kicker: season.seriesName,
      title: season.name ?? '',
      facts: [
        ?season.productionYear?.toString(),
        if (!_isWaiting) plural('episode_count', _episodes.length),
      ].join(' · '),
      note: takenNote,
      theme: _isWaiting ? null : season,
      actions: _isWaiting ? const [] : _actions(season),
      actionsNode: _actionsNode,
      onPlay: () => playWithKey(context, season),
      rowsNode: _rowsNode,
      isAutofocused: !_isWaiting && _episodes.isEmpty,
      instead: switch (_episodes) {
        _ when _isWaiting => LoadingPanel(focusNode: _rowsNode),
        [] => Center(child: Text(t('library_empty'), style: TextStyles.heading)),
        _ => null,
      },
      rows: (context) => RowList(
        count: _episodes.length,
        index: _index,
        extent: EpisodeRow.extentOf(context),
        focusNode: _rowsNode,
        isAutofocused: true,
        onMove: (index) => setState(() => _index = index),
        onSelect: (index) => openItem(context, _episodes[index]),
        onHold: (index) => unawaited(showItemMenu(context, _episodes[index])),
        onPlay: (index) => playWithKey(context, _episodes[index]),
        builder: (context, index, {required isFocused}) => EpisodeRow(episode: _episodes[index], isFocused: isFocused),
      ),
    );
  }

  List<RowAction> _actions(BaseItemDto season) {
    final played = playedAction(context, season);
    return pageActions(
      context,
      season,
      special: [favoriteAction(context, season)],
      [
        if (_episodes.any((episode) => canPlayItem(context, episode))) ...[
          PageAction(_playButton(season)),
          PageAction(
            RowAction(
              label: t('shuffle'),
              icon: AppIcons.shuffle,
              onSelect: () => unawaited(shuffleItem(context, season)),
            ),
          ),
        ],
        ?downloadPageAction(context, season),
        PageAction(
          Room.of(context).isNarrow
              ? playedButton(context, season)
              : RowAction(label: played.label, icon: played.icon, onSelect: played.onSelect),
          entry: played,
        ),
        if (season.overview?.isNotEmpty ?? false)
          PageAction(
            RowAction(label: t('about_more'), icon: AppIcons.info, onSelect: () => openAbout(context, season)),
          ),
      ],
    );
  }

  /// Says where it goes on, except on a TV: there the remote is on that episode already.
  RowAction _playButton(BaseItemDto season) {
    final next = Room.of(context).isAmple || season.isPlayed ? null : _episodes.elementAtOrNull(_firstUnwatched);
    return RowAction(
      label: next == null ? t('play') : describePlaying(next, isResuming: next.isStarted) ?? t('play'),
      detail: next?.remaining == null ? null : formatLeft(next!.remaining!),
      icon: AppIcons.play,
      isMain: true,
      onSelect: () => unawaited(playItem(context, season)),
    );
  }
}
