import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../library/item_abilities.dart';
import '../library/paged_list.dart';
import '../library/shelf.dart';
import '../observable.dart';
import '../ports.dart';
import '../realtime/server_events.dart';
import 'guide_settings.dart';
import 'programme.dart';
import 'programme_query.dart';

/// Channels, programmes and recordings, as the server has them.
class LiveTv {
  LiveTv({
    required JellyfinClient client,
    required String userId,
    required Profile profile,
    required ServerEvents events,
    required Logger logger,
    required Duration Function() steady,
    DateTime Function()? now,
  }) : _client = client,
       _userId = userId,
       _profile = profile,
       _logger = logger,
       _steady = steady,
       _now = now ?? DateTime.now,
       settings = GuideSettings(profile) {
    events.all.where((event) => _timerEvents.contains(event.type)).listen((_) => _changeSoon());
    // Whatever was said while the line was down is lost.
    events.isConnected.listen((isConnected) {
      if (isConnected) {
        _changeSoon();
        unawaited(_setClock());
      }
    });
    if (events.isConnected.value) {
      unawaited(_setClock());
    }
  }

  static const _timerEvents = {
    SessionMessageType.timerCreated,
    SessionMessageType.timerCancelled,
    SessionMessageType.seriesTimerCreated,
    SessionMessageType.seriesTimerCancelled,
  };
  static const _cardImages = [ImageType.primary, ImageType.thumb, ImageType.backdrop];
  static const _cardFields = [ItemFields.channelInfo, ItemFields.channelImage];

  final JellyfinClient _client;
  final String _userId;
  final Profile _profile;
  final Logger _logger;
  final DateTime Function() _now;

  /// Goes on evenly, also when the clock of this device is set.
  final Duration Function() _steady;
  final GuideSettings settings;

  /// Changes whenever something else may be recorded than before, so lists know to reload.
  final revision = Observable(0);
  Timer? _change;

  /// How far this device's clock is behind the server's.
  Duration _behind = Duration.zero;

  /// What [_zero] was when that was found out.
  late DateTime _knownZero = _zero;

  /// When [_steady] began, by this device's clock. Moves when that is set, which a TV may do some time after it
  /// was switched on.
  DateTime get _zero => _now().subtract(_steady());

  /// The server lets administrators do everything, whatever else it says about them.
  bool get canRecord =>
      (_profile.policy?.isAdministrator ?? false) || (_profile.policy?.enableLiveTvManagement ?? false);

  /// The time on the server, which is what the guide goes by.
  DateTime now() {
    final wasSet = _zero.difference(_knownZero).abs() >= clockTolerance;
    return wasSet ? _now() : _now().add(_behind);
  }

  /// Lists and lines of time are off by as much as the clock of this device, so nobody has to open the guide for this.
  Future<void> _setClock() async {
    if (!(_profile.policy?.enableLiveTvAccess ?? true)) {
      return;
    }

    try {
      await getGuideEnd();
    } on Exception catch (error) {
      _logger.debug('Could not find out what time it is on the server: $error');
    }
  }

  /// The server only names what changed by numbers nobody else knows, and one rule for a series brings
  /// hundreds of messages. So wait until it is quiet, then look again.
  void _changeSoon() {
    _change?.cancel();
    _change = Timer(timerQuiet, markChanged);
  }

  void markChanged() => revision.value++;

  /// How far ahead there can be a guide. Sets [now] by the server's clock too.
  Future<DateTime> getGuideEnd() async {
    final info = await _client.liveTv.getGuideInfo();
    final offset = (info.startDate ?? now()).difference(_now());
    _behind = offset.abs() < clockTolerance ? Duration.zero : offset;
    _knownZero = _zero;
    return info.endDate ?? now().add(guideReach);
  }

  PagedList<BaseItemDto> listChannels({ChannelFilter filter = ChannelFilter.all}) {
    bool? only(ChannelFilter wanted) => filter == wanted ? true : null;
    return PagedList(
      pageSize: channelPageSize,
      load: (start, limit) async {
        final page = await _client.liveTv.getLiveTvChannels(
          isFavorite: only(ChannelFilter.favorites),
          isMovie: only(ChannelFilter.movies),
          isSeries: only(ChannelFilter.series),
          isSports: only(ChannelFilter.sports),
          isKids: only(ChannelFilter.kids),
          isNews: only(ChannelFilter.news),
          enableFavoriteSorting: settings.hasFavoritesFirst.value,
          sortBy: settings.order.value.sortBy,
          sortOrder: settings.order.value.sortBy == null ? null : SortOrder.descending,
          addCurrentProgram: false,
          enableImageTypes: const [ImageType.primary],
          imageTypeLimit: 1,
          startIndex: start,
          limit: limit,
        );
        return (items: page.items, total: page.totalRecordCount ?? page.items.length);
      },
    );
  }

  /// Every channel at once, with little about each, to look one up by its number.
  Future<List<BaseItemDto>> getNumberedChannels() async => (await _client.liveTv.getLiveTvChannels(
    addCurrentProgram: false,
    enableUserData: false,
    enableImageTypes: const [ImageType.primary],
    imageTypeLimit: 1,
  )).items;

  Future<BaseItemDto> getChannel(String id) => _client.liveTv.getChannel(channelId: id);

  /// Everything that is on somewhere between [from] and [to], also when it runs over an edge.
  Future<List<BaseItemDto>> getGuide(
    List<String> channelIds, {
    required DateTime from,
    required DateTime to,
    List<ItemFields>? fields,
  }) async => (await _client.liveTv.getPrograms(
    // In an address, three hundred channels are too long for the server.
    body: GetProgramsDto.of(
      userId: _userId,
      channelIds: channelIds,
      minEndDate: from.add(const Duration(seconds: 1)),
      maxStartDate: to.subtract(const Duration(seconds: 1)),
      sortBy: const [ItemSortBy.startDate],
      enableImages: false,
      enableUserData: false,
      enableTotalRecordCount: false,
      fields: fields ?? [if (settings.isHdShown.value) ItemFields.isHD],
    ),
  )).items;

  /// Everything about one programme. Fails once it has left the guide.
  Future<BaseItemDto> getProgramme(String id) => _client.liveTv.getProgram(programId: id);

  /// The start of a list of programmes. Later ones are left out, because the server takes long to find them.
  Future<List<BaseItemDto>> getShelf(ProgrammeShelf shelf) async => shelf == ProgrammeShelf.onNow
      ? _getOnNow(limit: shelfLimit)
      : (await _findProgrammes(
          ProgrammeQuery(shelf: shelf, from: now(), to: now().add(shelfReach)),
          start: 0,
          limit: shelfLimit,
        )).items;

  /// A row for each list of programmes.
  List<Shelf> getProgrammeShelves() => [
    for (final shelf in ProgrammeShelf.values)
      Shelf(
        id: shelf.name,
        kind: shelf == ProgrammeShelf.onNow ? ShelfKind.onNow : ShelfKind.programmes,
        programmes: shelf,
        limit: shelfLimit,
        load: () => getShelf(shelf),
        logger: _logger,
      ),
  ];

  /// What is being recorded, what was recorded last, and where recordings are kept.
  List<Shelf> getRecordingShelves() => [
    Shelf(id: ShelfKind.recordings.name, kind: ShelfKind.recordings, load: getRunningRecordings, logger: _logger),
    Shelf(
      id: ShelfKind.recorded.name,
      kind: ShelfKind.recorded,
      limit: shelfLimit,
      load: _getLastRecorded,
      logger: _logger,
    ),
    Shelf(
      id: ShelfKind.recordingFolders.name,
      kind: ShelfKind.recordingFolders,
      load: getRecordingFolders,
      logger: _logger,
    ),
  ];

  /// The whole list behind a shelf.
  PagedList<BaseItemDto> listProgrammes(ProgrammeQuery query) => PagedList(
    pageSize: query.shelf == ProgrammeShelf.onNow ? onNowLimit : pageSize,
    load: (start, limit) async {
      if (query.shelf == ProgrammeShelf.onNow) {
        // The server has no second page of these. It would send the first one again.
        final items = await _getOnNow(limit: limit);
        return (items: items, total: items.length);
      }

      final page = await _findProgrammes(query, start: start, limit: limit, isCounted: true);
      return (items: page.items, total: page.totalRecordCount ?? page.items.length);
    },
  );

  /// The server cannot list the genres of programmes, so these come from the programmes themselves.
  Future<List<String>> getGenres(ProgrammeQuery query) async {
    final page = await _findProgrammes(
      query.copyWith(genre: () => null),
      start: 0,
      limit: genreSample,
      fields: const [ItemFields.genres],
    );
    return {for (final item in page.items) ...item.genres}.toList()..sort();
  }

  /// Live, new, favourite and often watched ones come first.
  Future<List<BaseItemDto>> _getOnNow({required int limit}) async => (await _client.liveTv.getRecommendedPrograms(
    isAiring: true,
    limit: limit,
    fields: _cardFields,
    enableImageTypes: _cardImages,
    imageTypeLimit: 1,
    enableUserData: false,
    enableTotalRecordCount: false,
  )).items;

  Future<BaseItemDtoQueryResult> _findProgrammes(
    ProgrammeQuery query, {
    required int start,
    required int limit,
    bool isCounted = false,
    List<ItemFields>? fields,
  }) => _client.liveTv.getLiveTvPrograms(
    hasAired: false,
    minEndDate: query.from,
    maxStartDate: query.to,
    isMovie: query.shelf.isMovie,
    isSports: query.shelf.isSports,
    isKids: query.shelf.isKids,
    isNews: query.shelf.isNews,
    isSeries: query.shelf.isSeries,
    genres: query.genre == null ? null : [query.genre!],
    sortBy: query.sort.fields,
    sortOrder: [query.sort.order],
    fields: fields ?? _cardFields,
    enableImages: fields == null,
    enableImageTypes: _cardImages,
    imageTypeLimit: 1,
    enableUserData: false,
    enableTotalRecordCount: isCounted,
    startIndex: start,
    limit: limit,
  );

  /// What comes on one channel, starting with what is on now.
  PagedList<BaseItemDto> listComing(String channelId) => PagedList(
    pageSize: pageSize,
    load: (start, limit) async {
      final page = await _client.liveTv.getLiveTvPrograms(
        channelIds: [channelId],
        hasAired: false,
        maxStartDate: now().add(programmeListReach),
        sortBy: const [ItemSortBy.startDate],
        enableImages: false,
        enableUserData: false,
        startIndex: start,
        limit: limit,
      );
      return (items: page.items, total: page.totalRecordCount ?? page.items.length);
    },
  );

  Future<List<BaseItemDto>> getRunningRecordings() async {
    final listed = await _client.liveTv.getRecordings(
      isInProgress: true,
      fields: const [ItemFields.channelInfo, ItemFields.overview],
      enableImageTypes: _cardImages,
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
    );
    final timers = await _client.liveTv.getTimers(isActive: true);
    final timerIds = {for (final recording in listed.items) recording.timerId};
    final missing = timers.items.where(
      (timer) => timer.status == RecordingStatus.inProgress && !timerIds.contains(timer.id),
    );
    return [...listed.items, ...(await Future.wait(missing.map(_findHiddenRecording))).nonNulls];
  }

  /// Recording the same film twice gives one title with two versions, and then the server lists only the first. Null
  /// when the recording has only just begun.
  Future<BaseItemDto?> _findHiddenRecording(TimerInfoDto timer) async {
    final titles = await _client.library.getItems(
      searchTerm: timer.name,
      recursive: true,
      mediaTypes: const [MediaType.video],
      fields: const [ItemFields.mediaSources],
      enableImages: false,
      enableTotalRecordCount: false,
      limit: pageSize,
    );
    for (final title in titles.items) {
      for (final MediaSourceInfo(:id, :runTimeTicks) in title.mediaSources) {
        if (id == null || id == title.id || runTimeTicks != null) {
          continue;
        }

        final version = await _client.library.getItem(itemId: id);
        if (version.timerId == timer.id) {
          // The server names a second version after its file.
          return BaseItemDto({...version.json, 'Name': ?timer.name});
        }
      }
    }
    return null;
  }

  /// The recording that is being made of [programme]. Null when there is none, not yet or not any more, or when it is
  /// not for this person to see.
  Future<BaseItemDto?> findRunningRecording(Programme programme) async =>
      (await getRunningRecordings()).where((recording) => recording.timerId == programme.timerId).firstOrNull;

  /// The same for one that may have only just begun. Gives up after a while, or when it is not [isWanted] any more.
  Future<BaseItemDto?> waitForRecording(Programme programme, {required bool Function() isWanted}) async {
    BaseItemDto? found;
    for (var tries = 0; found == null && tries < recordingArrivalTries && isWanted(); tries++) {
      await Future<void>.delayed(recordingArrivalInterval);
      found = await findRunningRecording(programme);
    }
    return found;
  }

  /// Finished ones, newest first.
  PagedList<BaseItemDto> listRecordings() => PagedList(
    pageSize: pageSize,
    load: (start, limit) async {
      final page = await _findRecordings(start: start, limit: limit, isCounted: true);
      return (items: page.items, total: page.totalRecordCount ?? page.items.length);
    },
  );

  Future<BaseItemDtoQueryResult> _findRecordings({required int start, required int limit, bool isCounted = false}) =>
      _client.liveTv.getRecordings(
        isInProgress: false,
        enableImageTypes: _cardImages,
        imageTypeLimit: 1,
        enableTotalRecordCount: isCounted,
        startIndex: start,
        limit: limit,
      );

  /// Once the library was scanned, the server also gives those that are still being made.
  Future<List<BaseItemDto>> _getLastRecorded() async {
    final page = await _findRecordings(start: 0, limit: shelfLimit * 2);
    return page.items.where((recording) => !recording.isRecordingNow).take(shelfLimit).toList();
  }

  Future<List<BaseItemDto>> getRecordingFolders() async => (await _client.liveTv.getRecordingFolders()).items;

  /// What will be recorded, soonest first. Without the filters the server adds everything that was called off.
  Future<List<TimerInfoDto>> getSchedule({String? seriesTimerId}) async => _bySoonest(
    (await _client.liveTv.getTimers(isActive: false, isScheduled: true, seriesTimerId: seriesTimerId)).items,
  );

  /// What is being recorded now.
  Future<List<TimerInfoDto>> getRunningTimers() async =>
      _bySoonest((await _client.liveTv.getTimers(isActive: true)).items);

  Future<List<SeriesTimerInfoDto>> getSeriesRules() async =>
      (await _client.liveTv.getSeriesTimers(sortBy: 'SortName', sortOrder: SortOrder.ascending)).items;

  Future<SeriesTimerInfoDto> getSeriesRule(String id) => _client.liveTv.getSeriesTimer(timerId: id);

  Future<TimerInfoDto> getTimer(String id) => _client.liveTv.getTimer(timerId: id);

  /// Records one showing. One that is on now starts at once.
  Future<void> record(String programmeId) => _changing(() async {
    final defaults = await _client.liveTv.getDefaultTimer(programId: programmeId);
    await _client.liveTv.createTimer(body: TimerInfoDto(defaults.json));
  });

  Future<void> recordSeries(String programmeId) => _changing(() async {
    final defaults = await _client.liveTv.getDefaultTimer(programId: programmeId);
    await _client.liveTv.createSeriesTimer(body: defaults);
  });

  /// Calls one recording off. What was recorded so far is kept.
  Future<void> cancelTimer(String id) => _changing(() => _client.liveTv.cancelTimer(timerId: id));

  /// Calls off everything a rule would record. What was recorded so far is kept.
  Future<void> cancelSeriesRule(String id) => _changing(() => _client.liveTv.cancelSeriesTimer(timerId: id));

  /// Takes the whole timer, because the server replaces what it has.
  Future<void> saveTimer(TimerInfoDto timer) =>
      _changing(() => _client.liveTv.updateTimer(timerId: timer.id!, body: timer));

  Future<void> saveSeriesRule(SeriesTimerInfoDto rule) =>
      _changing(() => _client.liveTv.updateSeriesTimer(timerId: rule.id!, body: rule));

  /// Also looks again after a failure, which often means that things were not as they seemed.
  Future<void> _changing(Future<void> Function() change) async {
    try {
      await change();
    } on RequestRejected catch (error) {
      _logger.debug('The server refused: $error');
      rethrow;
    } finally {
      markChanged();
    }
  }

  List<TimerInfoDto> _bySoonest(List<TimerInfoDto> timers) {
    DateTime start(TimerInfoDto timer) => timer.startDate ?? timer.programInfo?.startDate ?? now();
    return [...timers]..sort((a, b) => start(a).compareTo(start(b)));
  }
}
