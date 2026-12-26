import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/item_card.dart';
import '../components/load_view.dart';
import '../components/option_menu.dart';
import '../components/prepared_start.dart';
import '../components/room.dart';
import '../components/section_column.dart';
import '../constants.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'books/book_screen.dart';
import 'details/about_page.dart';
import 'details/details_heading.dart';
import 'details/details_page.dart';
import 'details/page_choice.dart';
import 'details/related_sections.dart';
import 'details/season_episodes.dart';
import 'details/season_rows.dart';
import 'item_menu.dart';
import 'open_item.dart';
import 'play_item.dart';
import 'requests/missing_around.dart';
import 'requests/more_to_ask.dart';
import 'track_options.dart';
import 'downloads/here_sign.dart';

/// One film, episode, series or anything else without a page of its own kind.
class DetailsScreen extends StatefulWidget {
  const DetailsScreen({super.key, required this.card});

  /// What is known about it already, which may be little more than its id.
  final BaseItemDto card;

  String get itemId => card.id!;

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  late final Session _session = SessionScope.of(context);
  late final void Function() _stop;
  final _reload = Observable(0);

  /// Why it loads again. Null when that is for another version.
  LibraryChange? _change;

  /// The version chosen here. Null leaves it to the server.
  String? _versionId;

  @override
  void initState() {
    super.initState();
    _stop = _session.library.revision.listen((_) => _loadAgain(_session.library.change));
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _loadAgain(LibraryChange? change) {
    _change = change;
    _reload.value++;
  }

  void _choose(String versionId) {
    _versionId = versionId;
    _loadAgain(null);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: LoadView(
      load: () => _session.details.load(widget.card, versionId: _versionId),
      reloadOn: _reload,
      update: (details) => switch (_change) {
        final LibraryChange change => details.after(change),
        null => details,
      },
      placeholder: DetailsPage.of(
        widget.card,
        backdrop: widget.card.backdrop ?? widget.card.wide,
        keepsTagline: widget.card.mayHaveTagline,
      ),
      builder: (context, details) =>
          _DetailsView(details: details, keepsTagline: widget.card.mayHaveTagline, onVersion: _choose),
    ),
  );
}

class _DetailsView extends StatefulWidget {
  const _DetailsView({required this.details, required this.keepsTagline, required this.onVersion});

  final ItemDetails details;

  /// See [DetailsHeading.keepsTagline].
  final bool keepsTagline;
  final ValueChanged<String> onVersion;

  @override
  State<_DetailsView> createState() => _DetailsViewState();
}

class _DetailsViewState extends State<_DetailsView> with FollowsDownloads {
  late final Session _session = SessionScope.of(context);
  RelatedItems _related = const RelatedItems();

  /// Whether all of that has come.
  bool _hasRelated = false;
  int _request = 0;
  Timer? _retry;

  /// Turning a phone changes what is around the page, but not the page.
  final _page = GlobalKey();

  /// Null leaves the choice to what was chosen for the series, or else to the server, which knows this person's languages.
  int? _audioIndex;
  int? _subtitleIndex;
  String? _seasonId;
  String? _highlightedSeasonId;
  Timer? _seasonChange;

  /// The episode someone is at in each season, for when the page gets another form.
  final _places = <String, RowPlace>{};
  bool? _isNarrow;

  /// How often it has had another one.
  int _turns = 0;
  late final List<void Function()> _stops;

  /// Since this page was opened.
  LastPlayed? _lastPlayed;

  BaseItemDto get _item => widget.details.item;

  @override
  BaseItemDto get followed => _item;

  BaseItemDto get _version => widget.details.version;

  bool get _isSeries => _item.type == BaseItemKind.series;

  bool get _canPlay => canPlayItem(context, _item);

  bool get _hasVersions => _item.mediaSources.length > 1;

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.player.lastPlayed.listen(_onPlayed),
      // A trailer elsewhere is not to be had on the screen of a car.
      ?ServicesScope.of(context).platform.car?.state.listen((_) => setState(() {})),
    ];
    unawaited(_loadRelated());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Room(:isNarrow) = Room.of(context);
    if (isNarrow != _isNarrow) {
      _isNarrow = isNarrow;
      _turns++;
    }
  }

  @override
  void didUpdateWidget(_DetailsView old) {
    super.didUpdateWidget(old);
    if (old.details == widget.details) {
      return;
    }

    final before = old.details.source;
    final after = widget.details.source;
    int? follow(int? index) {
      // Another file has other tracks.
      if (before == null || after == null || before.id != after.id) {
        return null;
      }

      return index == noSubtitles ? index : findRenumbered(index, before: before, after: after);
    }

    _audioIndex = follow(_audioIndex);
    _subtitleIndex = follow(_subtitleIndex);
    if (!widget.details.isInterim) {
      unawaited(_loadRelated());
    }
  }

  /// Both the button and the row of episodes move on, whichever the remote is on. Music that ends moves nothing.
  void _onPlayed(LastPlayed? last) {
    if (!_isInSeries(last?.item) && !_isInSeries(last?.upNext)) {
      return;
    }

    setState(() {
      _lastPlayed = last;
      _places.clear();
      if (_isInSeries(last?.upNext)) {
        _seasonId = last?.upNext?.seasonId ?? _seasonId;
      }
    });
  }

  bool _isInSeries(BaseItemDto? episode) =>
      episode?.seriesId != null && episode?.seriesId == (_isSeries ? _item.id : _item.seriesId);

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _seasonChange?.cancel();
    _retry?.cancel();
    super.dispose();
  }

  /// While the server cannot be reached, this tries again by itself.
  Future<void> _loadRelated() async {
    final request = ++_request;
    _retry?.cancel();
    final hasLiveTv = _session.profile.policy?.enableLiveTvAccess ?? false;
    bool isLate() => !mounted || request != _request;
    final related = await _session.details.loadRelated(
      _item,
      hasLiveTv: hasLiveTv,
      known: _related,
      onSeasons: (seasons) => isLate() ? null : setState(() => _related = _related.withSeasons(seasons)),
    );
    if (isLate()) {
      return;
    }

    setState(() {
      _related = related;
      _hasRelated = _hasRelated || related.isComplete;
    });
    if (!related.isComplete) {
      _retry = Timer(retryDelay, () => unawaited(_loadRelated()));
    }
  }

  void _play(BaseItemDto target, {required Duration from}) =>
      unawaited(_session.player.play(target, from: from, tracks: _tracksFor(target)));

  /// Another episode is another file.
  TrackChoice _tracksFor(BaseItemDto? target) => target?.id == _item.id
      ? TrackChoice(sourceId: _hasVersions ? _version.id : null, audioIndex: _audioIndex, subtitleIndex: _subtitleIndex)
      : const TrackChoice();

  void _goOn(BaseItemDto target, Duration position) =>
      _play(target, from: _session.player.getResumePoint(target, position));

  /// The same as the button to play, or the one for the next episode once this one was played.
  bool _onPlayKey() {
    final target = _next;
    if (target == null || _session.isAnythingOn) {
      return playWithKey(context, _item);
    }

    _goOn(target.item, target.position);
    return true;
  }

  Future<void> _playTrailers() => playLineup(context, _session.details.getTrailers(_item.id!).then(Lineup.new));

  ({BaseItemDto item, Duration position})? get _next => _playedOn ?? _target;

  /// What the play button starts, and where the server keeps how far it was watched.
  ({BaseItemDto item, Duration position})? get _target {
    if (!_canPlay) {
      return null;
    }

    if (_isSeries) {
      final next = widget.details.nextUp;
      return next == null ? null : (item: next, position: next.resumePosition);
    }

    return _item.isHolder ? null : (item: _item, position: _version.resumePosition);
  }

  /// Where to go on in the series after playing from the page of one of its episodes.
  ({BaseItemDto item, Duration position})? get _playedOn {
    final last = _lastPlayed;
    final upNext = last?.upNext;
    final isOther = _item.type == BaseItemKind.episode && _isInSeries(upNext) && upNext?.id != _item.id;
    return isOther ? (item: upNext!, position: last!.position) : null;
  }

  /// What comes after an episode that was watched, here or before.
  ({BaseItemDto item, Duration position})? get _following => switch (widget.details.following) {
    _ when !_canPlay => null,
    _ when _playedOn != null => _playedOn,
    final BaseItemDto next => (item: next, position: next.resumePosition),
    null => null,
  };

  List<RowAction> _actions({required List<ItemAction> special}) {
    final canRead = canReadItem(context, _item);
    return pageActions(context, _version, special: special, [
      if (canRead) ...[
        PageAction(
          RowAction(
            label: t(_item.isStarted ? 'read_on' : 'read'),
            icon: AppIcons.book,
            isMain: true,
            onSelect: () => openBook(context, _item),
          ),
        ),
        if (_item.isStarted)
          PageAction(
            RowAction(
              label: t('read_from_start'),
              icon: AppIcons.replay,
              onSelect: () => openBook(context, _item, isFromStart: true),
            ),
          ),
      ],
      if (_target case (:final item, :final position)) ...[
        PageAction(_playButton(item, position, icon: AppIcons.play, isMain: !canRead && _playedOn == null)),
        if (position > Duration.zero)
          PageAction(
            RowAction(
              label: t('play_from_start'),
              word: t('watch_from_start'),
              icon: AppIcons.replay,
              onSelect: () => _play(item, from: Duration.zero),
            ),
            isLater: _isSeries,
          ),
      ] else if (_canPlay && _item.isHolder && !_isSeries)
        PageAction(
          RowAction(
            label: t('play'),
            icon: AppIcons.play,
            isMain: true,
            onSelect: () => unawaited(playItem(context, _item)),
          ),
        ),
      if (_following case (:final item, :final position))
        PageAction(_playButton(item, position, icon: AppIcons.next, isMain: _playedOn != null, summons: _lastPlayed)),
      if (_item.hasTrailer ? () => unawaited(_playTrailers()) : trailerElsewhere(context, _item)
          case final VoidCallback onSelect when _session.profile.canPlayMedia)
        PageAction(RowAction(label: t('trailer'), icon: AppIcons.trailer, onSelect: onSelect), isLater: true),
      if (_canPlay && _item.isHolder)
        PageAction(
          RowAction(
            label: t('shuffle'),
            icon: AppIcons.shuffle,
            onSelect: () => unawaited(shuffleItem(context, _item)),
          ),
        ),
      ?downloadPageAction(context, _item),
      // All of a series is marked by few, and that is hard to take back.
      if (_item.canMarkPlayed)
        PageAction(playedButton(context, _version), entry: playedAction(context, _version), isLater: _isSeries),
      // The film itself, because that is what lists show.
      if (_item.canFavorite) PageAction(favoriteButton(context, _item), entry: favoriteAction(context, _item)),
    ]);
  }

  /// With [summons] it is where the highlight goes once something was played here.
  RowAction _playButton(
    BaseItemDto target,
    Duration position, {
    required IconData icon,
    required bool isMain,
    LastPlayed? summons,
  }) {
    final isOwn = target.id == _item.id;
    final left = (isOwn ? _version : target).leftFrom(position);
    return RowAction(
      label: _playLabel(target, position),
      word: isOwn && left != null ? t('resume_now') : null,
      detail: isMain && left != null ? formatLeft(left) : null,
      icon: icon,
      isMain: isMain,
      summons: isMain ? summons : null,
      onSelect: () => _goOn(target, position),
    );
  }

  String _playLabel(BaseItemDto target, Duration position) {
    final isResuming = position > Duration.zero;
    return (target.id == _item.id ? null : describePlaying(target, isResuming: isResuming)) ??
        (isResuming ? t('resume', {'position': formatClock(position)}) : t('play'));
  }

  /// The version and the tracks, where there is something to choose.
  List<PageChoice> _choices() {
    if (_target == null || _isSeries) {
      return const [];
    }

    final audio = widget.details.tracks(MediaStreamType.audio);
    final subtitles = widget.details.tracks(MediaStreamType.subtitle);
    final source = widget.details.source;
    final recalled = source == null ? const TrackChoice() : _session.player.recallTracks(_item, source);
    final given = source == null ? null : _session.player.findSound(_item, source) ?? source.defaultAudioStreamIndex;
    final audioIndex = _audioIndex ?? recalled.audioIndex ?? given;
    final shown = source == null
        ? null
        : _session.player.findSubtitles(_item, source, heard: audioIndex) ?? source.defaultSubtitleStreamIndex;
    final subtitleIndex = _subtitleIndex ?? recalled.subtitleIndex ?? shown ?? noSubtitles;
    return [
      if (_hasVersions)
        _choice(
          t('version'),
          AppIcons.versions,
          selected: _version.id!,
          options: [for (final source in _item.mediaSources) Option(value: source.id!, label: source.name ?? '')],
          onChoose: widget.onVersion,
        ),
      if (audio.length > 1)
        _choice(
          t('audio'),
          AppIcons.audio,
          selected: audioIndex ?? audio.first.index!,
          options: trackOptions(_session, audio, selected: audioIndex),
          onChoose: (index) => setState(() => _audioIndex = index),
        ),
      if (subtitles.isNotEmpty)
        _choice(
          t('subtitles'),
          AppIcons.subtitles,
          selected: subtitleIndex,
          options: [
            Option(value: noSubtitles, label: t('off')),
            ...trackOptions(_session, subtitles, selected: subtitleIndex),
          ],
          onChoose: (index) => setState(() => _subtitleIndex = index),
        ),
    ];
  }

  PageChoice _choice<T>(
    String label,
    IconData icon, {
    required T selected,
    required List<Option<T>> options,
    required ValueChanged<T> onChoose,
  }) {
    final current = options.where((option) => option.value == selected).firstOrNull ?? options.first;
    return PageChoice(
      name: label,
      value: current.label,
      icon: icon,
      onSelect: () async {
        final choice = await showOptions(context, title: label, options: options, selected: selected);
        if (choice != null && mounted) {
          onChoose(choice.value);
        }
      },
    );
  }

  /// The season whose episodes are on show, and its place among the others. Those come later, and must not lead away
  /// from it.
  ({String? id, int place}) get _shownSeason {
    final seasons = _related.seasons;
    final chosen = seasons.indexWhere((season) => season.id == _seasonId);
    if (chosen >= 0) {
      return (id: _seasonId, place: chosen);
    }

    final episode = widget.details.nextUp ?? _item;
    final place = findSeason(seasons, episode);
    // Of an episode that is not there, the server may not show the season either.
    final isSure = place >= 0 || !episode.isMissing;
    return episode.seasonId != null && isSure
        ? (id: episode.seasonId, place: place)
        : (id: seasons.firstOrNull?.id, place: 0);
  }

  /// Waits for the highlight to rest, so passing over a season does not load it. What comes after the seasons has no
  /// episodes, so there those on screen stay.
  void _onSeason(int index) {
    _seasonChange?.cancel();
    _highlightedSeasonId = _related.seasons.elementAtOrNull(index)?.id;
    _seasonChange = Timer(backdropDelay, _showSeason);
  }

  void _showSeason() {
    _seasonChange?.cancel();
    if (_highlightedSeasonId != null) {
      setState(() => _seasonId = _highlightedSeasonId);
    }
  }

  /// Going down leads to the episodes of the highlighted season, also when it has not been shown yet.
  bool _onSeasonPress(RemotePress press) {
    if (press.key == RemoteKey.down) {
      _showSeason();
    }
    return false;
  }

  /// A finger, and on a narrow page the mouse, first shows what is in a season, and opens it when it is on show. For the
  /// keys that happens on the way, see [_onSeason].
  void _selectSeason(int index) {
    final season = _related.seasons[index];
    final isTab = switch (Hands.of(context)?.inUse.value) {
      Hand.finger => true,
      Hand.mouse => Room.of(context).isNarrow,
      Hand.keys || null => false,
    };
    if (!isTab || index == _shownSeason.place) {
      return openItem(context, season);
    }

    _seasonChange?.cancel();
    setState(() => _seasonId = season.id);
  }

  /// With [more] at the end, for the seasons that are not here. The [episodes] of the one on show follow, or a row of
  /// them.
  List<Section> _seasonSections({required RowAction? more, required List<Section>? episodes}) {
    final (id: seasonId, :place) = _shownSeason;
    final seriesId = _isSeries ? _item.id : _item.seriesId;
    if (seriesId == null || (seasonId == null && more == null)) {
      return const [];
    }

    return [
      Section(
        id: 'seasons',
        height: 66,
        // Their row keeps its room until they are there.
        canFocus: _related.seasons.isNotEmpty || more != null,
        builder: (node, {required isAutofocused}) => Padding(
          padding: Room.marginsOf(context, inset: 20),
          child: ButtonRow(
            focusNode: node,
            isQuiet: true,
            onHighlight: _onSeason,
            onPress: _onSeasonPress,
            actions: [
              for (final (index, season) in _related.seasons.indexed)
                RowAction(
                  label: season.name ?? '',
                  icon: season.isPlayed ? AppIcons.check : null,
                  isOn: index == place,
                  onSelect: () => _selectSeason(index),
                ),
              ?more,
            ],
          ),
        ),
      ),
      if (episodes != null)
        ...episodes
      else if (seasonId != null)
        Section(
          id: 'episodes',
          height: SeasonEpisodes.heightOf(context),
          place: _placeIn(seasonId),
          builder: (node, {required isAutofocused}) => SeasonEpisodes(
            // Each season keeps a place of its own in the row, until someone was elsewhere in it upright.
            key: PageStorageKey((seasonId, _turns)),
            seriesId: seriesId,
            seasonId: seasonId,
            currentId: widget.details.nextUp?.id ?? _item.id,
            lastPlayed: _lastPlayed,
            pageId: _item.id,
            place: _placeIn(seasonId),
            focusNode: node,
            // From one episode to the next, Back still leads out of the series in one step.
            onSelect: (episode) => openItem(context, episode, isReplacing: _item.type == BaseItemKind.episode),
          ),
        ),
    ];
  }

  RowPlace _placeIn(String seasonId) => _places.putIfAbsent(seasonId, RowPlace.new);

  void _playOne(BaseItemDto item) => unawaited(playItem(context, item));

  List<Section> _sections({required RowAction? moreSeasons, required List<Section>? episodes}) {
    final castAndCrew = _item.castAndCrew;
    final guests = _item.guestStars;
    return [
      if (_related.parts.isNotEmpty)
        itemSection(
          context,
          id: 'parts',
          title: t('parts'),
          items: _related.parts,
          shape: CardShape.wide,
          caption: _captionPart,
          onSelect: _playOne,
        ),
      if (_related.volumes.isNotEmpty)
        itemSection(
          context,
          id: 'volumes',
          title: _item.wholeName!,
          items: _related.volumes,
          caption: (volume) => (
            title: volume.name ?? '',
            detail: switch (volume.runtime) {
              final Duration runtime when volume.isPlayable => formatRuntime(runtime),
              _ => volume.years,
            },
          ),
          initialIndex: max(0, _related.volumes.indexWhere((volume) => volume.id == _item.id)),
          // As with episodes, Back leads out of the series in one step.
          onSelect: (volume) => volume.id == _item.id ? null : openItem(context, volume, isReplacing: true),
        ),
      ..._seasonSections(more: moreSeasons, episodes: episodes),
      if (castAndCrew.isNotEmpty)
        creditSection(context, id: 'cast', title: t(_item.isBook ? 'people' : 'cast_and_crew'), credits: castAndCrew),
      if (guests.isNotEmpty) creditSection(context, id: 'guests', title: t('guest_stars'), credits: guests),
      // The server makes these pictures only when it is told to. An audiobook has none, and its chapters matter more.
      if (_canPlay && (_version.chapters.firstOrNull?.imageTag != null || _item.isBook && _version.chapters.length > 1))
        chapterSection(context, _version, onSelect: (start) => _play(_item, from: start)),
      if (_related.extras.isNotEmpty)
        itemSection(
          context,
          id: 'extras',
          title: t('extras'),
          items: _related.extras,
          shape: CardShape.wide,
          caption: (item) => (title: item.name ?? '', detail: describeExtra(item.extraType)),
          onSelect: _playOne,
        ),
      if (_related.programs.isNotEmpty)
        itemSection(
          context,
          id: 'programs',
          title: t('on_tv'),
          items: _related.programs,
          shape: CardShape.wide,
          caption: _captionProgram,
        ),
      if (_related.collections.isNotEmpty)
        itemSection(context, id: 'collections', title: t('collections'), items: _related.collections),
      if (_related.similar.isNotEmpty)
        itemSection(context, id: 'similar', title: t('more_like_this'), items: _related.similar),
      ?exploreSection(context, _item),
    ];
  }

  /// They all have the name of the film. The film itself is the first.
  Caption _captionPart(BaseItemDto part) => (
    title: t('part_number', {'number': _related.parts.indexOf(part) + 2}),
    detail: part.runtime == null ? null : formatRuntime(part.runtime!),
  );

  Caption _captionProgram(BaseItemDto program) {
    final start = program.startDate?.toLocal();
    return (
      title: program.episodeTitle ?? program.name ?? '',
      detail: [if (start != null) '${formatDate(start)}, ${formatTime(start)}', ?program.channelName].join(' · '),
    );
  }

  /// What it is on this device, and what the server does not know of it yet.
  Widget? _buildNote() {
    final notes = [
      ?takenNote,
      // What was done here without the server is there again once somebody has told it.
      if (_session.here?.isUntold(_item.id!) ?? false) t('download_told_later'),
    ];
    return notes.isEmpty
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [for (final note in notes) Text(note, style: TextStyles.small)],
          );
  }

  @override
  Widget build(BuildContext context) {
    final seasonId = _shownSeason.id;
    return _isSeries && seasonId != null && !Room.of(context).isAmple
        ? SeasonRows(
            seriesId: _item.id!,
            seasonId: seasonId,
            currentId: widget.details.nextUp?.id,
            lastPlayed: _lastPlayed,
            place: _placeIn(seasonId),
            isShown: Room.of(context).isNarrow,
            onSelect: (episode) => openItem(context, episode),
            builder: (_, episodes) => _buildPage(episodes),
          )
        : _buildPage(null);
  }

  /// With the [episodes] of the season on show under each other, where a row of them would show only one at a time.
  Widget _buildPage(List<Section>? episodes) => PreparedStart(
    key: _page,
    item: _next?.item,
    from: _next?.position ?? Duration.zero,
    tracks: _tracksFor(_next?.item),
    child: MoreToAsk(
      item: _item,
      isReady: _hasRelated,
      about: [for (final season in _related.seasons) season.id].join(' '),
      builder: (_, {seasons, required actions}) {
        final sections = _sections(moreSeasons: seasons, episodes: episodes);
        return MissingAround(
          item: _item,
          isReady: _hasRelated,
          isOnlyRow: sections.isEmpty,
          builder: (context, missing) => DetailsPage(
            backdrop: _item.backdrop ?? _item.wide,
            theme: _item,
            heading: (node) =>
                DetailsHeading(item: _item, version: _version, keepsTagline: widget.keepsTagline, focusNode: node),
            canOpenHeading: hasAbout(_item),
            note: _buildNote(),
            onPlay: _onPlayKey,
            actions: _actions(special: actions),
            choices: _choices(),
            sections: [...sections, if (missing.isNotEmpty) missingSection(context, missing)],
          ),
        );
      },
    ),
  );
}
