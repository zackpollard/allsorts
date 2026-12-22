import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/backdrop.dart';
import '../components/button_row.dart';
import '../components/item_card.dart';
import '../components/item_heading.dart';
import '../components/load_view.dart';
import '../components/section_column.dart';
import '../components/shelf_row.dart';
import '../components/theme_media.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import 'item_menu.dart';
import 'open_item.dart';

class _Details {
  const _Details({required this.item, required this.seasons, required this.similar, required this.nextUp});

  final BaseItemDto item;
  final List<BaseItemDto> seasons;
  final List<BaseItemDto> similar;

  /// For a series, the episode its play button starts.
  final BaseItemDto? nextUp;
}

/// One film, episode or series, with what to do about it.
class DetailsScreen extends StatelessWidget {
  const DetailsScreen({super.key, required this.itemId});

  final String itemId;

  /// The page is useful without its extras, so only the item itself may fail it.
  Future<_Details> _load(Session session, Logger logger) async {
    final library = session.library;
    Future<T> optional<T>(Future<T> request, T fallback) => request.onError<Exception>((error, stack) {
      logger.error('Part of the page failed', error, stack);
      return fallback;
    });

    final similar = optional(library.getSimilar(itemId), const <BaseItemDto>[]);
    final item = await library.getItem(itemId);
    final seriesId = item.type == BaseItemKind.series ? item.id : item.seriesId;
    final isSeries = item.type == BaseItemKind.series;
    final seasons = seriesId == null ? null : optional(library.getSeasons(seriesId), const <BaseItemDto>[]);
    final nextUp = isSeries ? optional(library.getSeriesNextUp(itemId), null) : null;
    return _Details(item: item, seasons: await seasons ?? const [], similar: await similar, nextUp: await nextUp);
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final logger = ServicesScope.of(context).logger;
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        load: () => _load(session, logger),
        reloadOn: session.library.revision,
        builder: (context, details) => _DetailsView(details: details),
      ),
    );
  }
}

class _DetailsView extends StatefulWidget {
  const _DetailsView({required this.details});

  final _Details details;

  @override
  State<_DetailsView> createState() => _DetailsViewState();
}

class _DetailsViewState extends State<_DetailsView> {
  late final Session _session = SessionScope.of(context);
  late String? _seasonId = _firstSeasonId;

  BaseItemDto get _item => widget.details.item;

  String? get _firstSeasonId {
    final wanted = widget.details.nextUp?.seasonId ?? _item.seasonId ?? _item.id;
    final seasons = widget.details.seasons;
    return (seasons.where((season) => season.id == wanted).firstOrNull ?? seasons.firstOrNull)?.id;
  }

  void _play(BaseItemDto item, {required Duration from}) => unawaited(_session.player.play(item, from: from));

  /// The screen reloads by itself once the server has taken the change.
  Future<void> _mark(Future<void> change) async {
    try {
      await change;
    } on Exception catch (error, stack) {
      if (mounted) {
        ServicesScope.of(context).logger.error('Could not mark the item', error, stack);
      }
    }
  }

  List<RowAction> _actions() {
    final target = _item.type == BaseItemKind.series ? widget.details.nextUp : (_item.isPlayable ? _item : null);
    final library = _session.library;
    return [
      if (target != null) ...[
        RowAction(
          label: _playLabel(target),
          icon: AppIcons.play,
          onSelect: () => _play(target, from: target.resumePosition),
        ),
        if (target.resumePosition > Duration.zero)
          RowAction(
            label: t('play_from_start'),
            icon: AppIcons.replay,
            onSelect: () => _play(target, from: Duration.zero),
          ),
      ],
      RowAction(
        label: t('watched'),
        icon: _item.isPlayed ? AppIcons.watched : AppIcons.check,
        isOn: _item.isPlayed,
        onSelect: () => unawaited(_mark(library.setPlayed(_item.id!, isPlayed: !_item.isPlayed))),
      ),
      RowAction(
        label: t('favorite'),
        icon: _item.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
        isOn: _item.isFavorite,
        onSelect: () => unawaited(_mark(library.setFavorite(_item.id!, isFavorite: !_item.isFavorite))),
      ),
    ];
  }

  String _playLabel(BaseItemDto target) {
    final isResuming = target.resumePosition > Duration.zero;
    final code = target.episodeCode;
    if (_item.type == BaseItemKind.series && code != null) {
      return t(isResuming ? 'resume_episode' : 'play_episode', {'episode': code});
    }

    return isResuming ? t('resume', {'position': formatClock(target.resumePosition)}) : t('play');
  }

  @override
  Widget build(BuildContext context) {
    final seasons = widget.details.seasons;
    return Stack(
      children: [
        Positioned.fill(child: Backdrop(artwork: _item.backdrop ?? _item.wide)),
        Positioned.fill(child: ThemeMedia(item: _item)),
        Positioned.fill(
          child: SectionColumn(
            peek: 60,
            sections: [
              Section(
                id: 'heading',
                height: 440,
                builder: (node, {required isAutofocused}) => Padding(
                  padding: const EdgeInsets.fromLTRB(Sizes.gutter, 90, Sizes.gutter, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 26,
                    children: [
                      SizedBox(width: 700, child: ItemHeading(item: _item, summaryLines: 3, hasLogo: true)),
                      ButtonRow(focusNode: node, isAutofocused: isAutofocused, actions: _actions()),
                    ],
                  ),
                ),
              ),
              if (seasons.length > 1)
                Section(
                  id: 'seasons',
                  height: 66,
                  builder: (node, {required isAutofocused}) => Padding(
                    padding: const EdgeInsetsDirectional.only(start: Sizes.gutter - 20),
                    child: ButtonRow(
                      focusNode: node,
                      isQuiet: true,
                      onHighlight: (index) => setState(() => _seasonId = seasons[index].id),
                      actions: [
                        for (final season in seasons)
                          RowAction(
                            label: season.name ?? '',
                            isOn: season.id == _seasonId,
                            onSelect: () => setState(() => _seasonId = season.id),
                          ),
                      ],
                    ),
                  ),
                ),
              if (_seasonId case final String seasonId)
                Section(
                  id: 'episodes',
                  height: ShelfRow.heightFor(CardShape.wide),
                  builder: (node, {required isAutofocused}) => _Episodes(
                    key: ValueKey(seasonId),
                    seriesId: _item.type == BaseItemKind.series ? _item.id! : _item.seriesId!,
                    seasonId: seasonId,
                    currentId: widget.details.nextUp?.id ?? _item.id,
                    focusNode: node,
                  ),
                ),
              if (widget.details.similar.isNotEmpty)
                Section(
                  id: 'similar',
                  height: ShelfRow.heightFor(CardShape.poster),
                  builder: (node, {required isAutofocused}) => ShelfRow(
                    title: t('more_like_this'),
                    items: widget.details.similar,
                    shape: CardShape.poster,
                    focusNode: node,
                    onSelect: (item) => openItem(context, item),
                    onHold: (item) => unawaited(showItemMenu(context, item)),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The episodes of one season, starting at the one to watch.
class _Episodes extends StatelessWidget {
  const _Episodes({
    super.key,
    required this.seriesId,
    required this.seasonId,
    required this.currentId,
    required this.focusNode,
  });

  final String seriesId;
  final String seasonId;
  final String? currentId;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final library = SessionScope.of(context).library;
    return LoadView(
      load: () => library.getEpisodes(seriesId: seriesId, seasonId: seasonId),
      reloadOn: library.revision,
      focusNode: focusNode,
      builder: (context, episodes) {
        final current = episodes.indexWhere((episode) => episode.id == currentId);
        return ShelfRow(
          title: t('episodes'),
          items: episodes,
          shape: CardShape.wide,
          caption: captionInSeries,
          focusNode: focusNode,
          initialIndex: current < 0 ? 0 : current,
          onSelect: (item) => openItem(context, item),
          onHold: (item) => unawaited(showItemMenu(context, item)),
        );
      },
    );
  }
}
