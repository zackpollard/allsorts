import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../live_tv/live_tv.dart';
import '../live_tv/programme_query.dart';
import '../observable.dart';
import '../ports.dart';
import '../preferences.dart';
import 'home_rows.dart';
import 'home_suggestions.dart';
import 'item_query.dart';
import 'item_source.dart';
import 'keep_watching.dart';
import 'kept_views.dart';
import 'library.dart';
import 'shelf.dart';

/// What a row of the home screen can hold. [stored] is what the official apps call it.
enum HomeSection {
  libraries('smalllibrarytiles', ShelfKind.libraries),
  libraryButtons('librarybuttons', ShelfKind.libraryButtons),
  continueWatching('resume', ShelfKind.continueWatching),
  continueListening('resumeaudio', ShelfKind.continueListening),
  continueReading('resumebook', ShelfKind.continueReading),
  onNow('livetv', ShelfKind.onNow),
  nextUp('nextup', ShelfKind.nextUp),
  latest('latestmedia', ShelfKind.latest),
  recordings('activerecordings', ShelfKind.recordings),
  none('none', null);

  const HomeSection(this.stored, this.kind);

  final String stored;
  final ShelfKind? kind;

  /// Only for those who may watch live TV.
  bool get isLiveTv => this == onNow || this == recordings;

  /// What someone gets who never chose. The official apps start with the libraries, which here always stand above
  /// the rows already.
  static const defaults = [
    none,
    continueWatching,
    continueListening,
    continueReading,
    onNow,
    nextUp,
    latest,
    none,
    none,
    none,
  ];
}

const _withoutNews = {CollectionType.playlists, CollectionType.livetv, CollectionType.boxsets, CollectionType.folders};

/// Whether something can be new in a library. In collections and the like are only things that are new elsewhere.
bool hasNews(BaseItemDto library) =>
    library.type != BaseItemKind.channel && !_withoutNews.contains(library.collectionType);

/// The highlighted item is described above the rows.
const _fields = [...cardFields, ItemFields.overview];

/// The home screen as its owner arranged it. Shares the arrangement with the official apps.
///
/// Lives as long as the session, so that going back to it shows at once what was there. What is on TV loads
/// again when the revision of the recordings changes.
class Home {
  Home({
    required JellyfinClient client,
    required Library library,
    required Profile profile,
    required PersonPreferences preferences,
    required Logger logger,
    required LiveTv liveTv,
    required KeptViews kept,
  }) : _client = client,
       _library = library,
       _profile = profile,
       _preferences = preferences,
       _logger = logger,
       _liveTv = liveTv,
       _kept = kept {
    library.revision.listen((_) => _onChange());
    liveTv.revision.listen((_) => shelves.reload(const {ShelfKind.onNow, ShelfKind.recordings}));
    _arrangement = _describe(profile.user.value);
    profile.user.listen(_onPerson);
    for (final slot in slots) {
      slot.listen((_) => _arrangeSoon());
    }
    for (final setting in [preferences.nextUpDays, preferences.isRewatching]) {
      setting.listen((_) => shelves.reload(const {ShelfKind.nextUp, ShelfKind.keepWatching}));
    }
    for (final setting in [preferences.isNextUpMerged, preferences.pinnedRows]) {
      setting.listen((_) => _arrangeSoon());
    }
    preferences.hasSuggestions.listen((_) => _suggest());
  }

  final JellyfinClient _client;
  final Library _library;
  final Profile _profile;
  final PersonPreferences _preferences;
  final Logger _logger;
  final LiveTv _liveTv;
  final KeptViews _kept;
  final shelves = Shelves();
  late final _source = ItemSource(_client, fields: _fields);

  late final _suggestions = HomeSuggestions(
    client: _client,
    preferences: _preferences,
    source: _source,
    logger: _logger,
    now: _liveTv.now,
  );

  /// Changes when there may be other libraries, or in another order.
  final viewsRevision = Observable(0);

  /// What each row holds, from the top.
  late final List<Observable<String>> slots = [
    for (final (index, section) in HomeSection.defaults.indexed)
      _profile.custom('homesection$index', initial: section.stored),
  ];

  /// Those in [slots] and what someone pinned between them.
  late final rows = HomeRows(preferences: _preferences, slots: slots.length);

  /// The one someone opened last, for whoever goes on from there to search.
  final lastLibrary = Observable<BaseItemDto?>(null);

  List<BaseItemDto>? _views;
  int _attempt = 0;
  String? _arrangement;
  bool _isDue = false;
  bool _isSuggesting = false;

  /// These can stand in one row, in the place of the first of them.
  static const _merged = {HomeSection.continueWatching, HomeSection.nextUp};

  /// What a slot holds now. Old versions wrote `folders` for the first default.
  HomeSection sectionIn(int slot) =>
      HomeSection.values.where((section) => section.stored == slots[slot].value).firstOrNull ??
      HomeSection.defaults[slot];

  /// Puts something in a row. If it was in another one, the two change places.
  void place(int slot, HomeSection section) {
    final before = slots[slot].value;
    for (final (index, other) in slots.indexed) {
      if (index != slot && section != HomeSection.none && sectionIn(index) == section) {
        other.value = before;
      }
    }
    slots[slot].value = section.stored;
  }

  /// The libraries there were last time. They never make a row: the server hands out what is new in a library also to
  /// people who may no longer see it, and what is new anywhere for one that is gone.
  List<BaseItemDto>? get keptViews => _kept.read();

  /// The one of these libraries that has a place of its own where there is room for only one. What is on TV and music
  /// come first for someone who never chose, or whose choice is gone. Null without any library.
  BaseItemDto? thirdPlaceIn(List<BaseItemDto> views) {
    BaseItemDto? find(bool Function(BaseItemDto view) test) => views.where(test).firstOrNull;
    return find((view) => view.id == _preferences.thirdPlace.value) ??
        find((view) => view.collectionType == CollectionType.livetv) ??
        find((view) => view.collectionType == CollectionType.music) ??
        views.firstOrNull;
  }

  /// Asks which libraries there are, and shows the rows for them.
  Future<List<BaseItemDto>> loadViews() async {
    final attempt = ++_attempt;
    final views = await _library.getViews();
    if (attempt == _attempt) {
      unawaited(_kept.write(views));
      unawaited(show(views));
    }
    return views;
  }

  /// Shows rows for these libraries, once it is known which rows.
  Future<void> show(List<BaseItemDto> views) async {
    await _profile.load();
    _views = views;
    _arrange();
    unawaited(_suggest());
  }

  /// Programmes end while nobody touches anything, and so do days.
  void renew() {
    unawaited(shelves.renewProgrammes(_liveTv.now()));
    unawaited(_suggest());
  }

  /// Waits for all other rows, so that it never holds those up.
  Future<void> _suggest() async {
    if (_isSuggesting || _views == null) {
      return;
    }

    _isSuggesting = true;
    await shelves.ensure();
    final configuration = _profile.user.value?.configuration;
    final isChanged = await _suggestions.renew(
      _views!,
      leftOut: {
        for (final id in [...?configuration?.myMediaExcludes, ...?configuration?.latestItemsExcludes])
          id.replaceAll('-', ''),
      },
    );
    _isSuggesting = false;
    if (isChanged) {
      _arrange();
    }
  }

  void _onChange() {
    final change = _library.change;
    if (change.isContent) {
      viewsRevision.value++;
    }
    shelves.refresh(change);
  }

  /// The server decides which libraries there are and what is new in them, so ask again once it has taken a setting.
  void _onPerson(UserDto? person) {
    final arrangement = _describe(person);
    final isChanged = _arrangement != null && _arrangement != arrangement;
    _arrangement = arrangement;
    if (isChanged) {
      viewsRevision.value++;
    }
    // Someone the server could not tell about at first may have more rows than were known.
    _arrange();
    if (isChanged) {
      shelves.load();
    }
  }

  /// Everything about someone that decides what their home shows.
  static String? _describe(UserDto? person) {
    final configuration = person?.configuration;
    return person == null
        ? null
        : [
            configuration?.orderedViews,
            configuration?.myMediaExcludes,
            configuration?.groupedFolders,
            configuration?.latestItemsExcludes,
            configuration?.hidePlayedInLatest,
            person.policy?.enableLiveTvAccess,
          ].join(';');
  }

  /// Rows change together when the settings arrive.
  void _arrangeSoon() {
    if (!_isDue) {
      _isDue = true;
      scheduleMicrotask(_arrange);
    }
  }

  void _arrange() {
    _isDue = false;
    final views = _views;
    if (views == null) {
      return;
    }

    // Twice the same row helps nobody.
    final seen = <HomeSection>{};
    bool isNew(HomeSection section) =>
        !(_preferences.isNextUpMerged.value && _merged.contains(section) && seen.any(_merged.contains)) &&
        seen.add(section);
    shelves.show([
      for (final row in rows.all)
        ...switch (row) {
          PinnedRow() => [_pinned(row)],
          HomeSlot(:final index) => switch (sectionIn(index)) {
            final section when isNew(section) => _shelvesFor(section, views),
            _ => const [],
          },
        },
      ..._suggestions.rows,
    ]);
  }

  List<Shelf> _shelvesFor(HomeSection section, List<BaseItemDto> views) => switch (section) {
    HomeSection.none => const [],
    _ when _preferences.isNextUpMerged.value && _merged.contains(section) => [
      Shelf(id: 'keep watching', kind: ShelfKind.keepWatching, load: _getKeepWatching, logger: _logger),
    ],
    _ when section.isLiveTv && !(_profile.policy?.enableLiveTvAccess ?? false) => const [],
    HomeSection.libraries || HomeSection.libraryButtons => [Shelf.of(views, id: section.name, kind: section.kind!)],
    HomeSection.latest => [
      for (final view in views)
        if (_hasLatest(view)) _latest(view),
    ],
    HomeSection.continueWatching => [_shelf(section, () => getResume(MediaType.video))],
    HomeSection.continueListening => [_shelf(section, () => getResume(MediaType.audio))],
    HomeSection.continueReading => [_shelf(section, () => getResume(MediaType.book))],
    HomeSection.onNow => [_shelf(section, _getOnNow, programmes: ProgrammeShelf.onNow, limit: nextUpLimit)],
    HomeSection.nextUp => [_shelf(section, getNextUp)],
    HomeSection.recordings => [_shelf(section, _liveTv.getRunningRecordings)],
  };

  bool _hasLatest(BaseItemDto view) {
    final excluded = _profile.user.value?.configuration?.latestItemsExcludes ?? const [];
    return hasNews(view) && !excluded.any((id) => id.replaceAll('-', '') == view.id);
  }

  Shelf _shelf(
    HomeSection section,
    Future<List<BaseItemDto>> Function() load, {
    ProgrammeShelf? programmes,
    int? limit,
  }) => Shelf(id: section.name, kind: section.kind!, programmes: programmes, limit: limit, load: load, logger: _logger);

  Shelf _pinned(PinnedRow row) {
    final PinnedRow(:id, :type, :name) = row;
    ItemQuery random(ItemQuery query) => query.copyWith(sort: ItemSort.random);
    final load = switch (type) {
      BaseItemKind.genre => _source.keep(
        () => _source.getFirst(random(ItemQuery.about(row.item)), limit: genreShelfLimit),
      ),
      BaseItemKind.musicGenre => _source.keep(
        () => _source.getFirst(
          random(ItemQuery(kinds: const [BaseItemKind.musicAlbum], genreIds: [id])),
          limit: genreShelfLimit,
        ),
      ),
      BaseItemKind.playlist => () => _getEntries(id),
      _ => () => _getContents(id),
    };
    return Shelf(
      id: '${ShelfKind.pinned.name} $id $name',
      kind: ShelfKind.pinned,
      name: name,
      subject: row.item,
      limit: type == BaseItemKind.genre || type == BaseItemKind.musicGenre ? genreShelfLimit : shelfLimit,
      load: () async => await _isStillThere(row) ? await load() : const [],
      logger: _logger,
    );
  }

  /// Asked for what is in something that was deleted, the server answers with everything it has.
  Future<bool> _isStillThere(PinnedRow row) async {
    try {
      final BaseItemDto(:name) = await _library.getItem(row.id);
      if (name != null && name != row.name) {
        rows.rename(row.id, name);
      }
      return true;
    } on RequestRejected catch (error) {
      if (error.statusCode != 404) {
        rethrow;
      }

      rows.remove(row.id);
      return false;
    }
  }

  /// Without an order in the request, the server answers in the collection's own.
  Future<List<BaseItemDto>> _getContents(String collectionId) async => (await _client.library.getItems(
    parentId: collectionId,
    limit: shelfLimit,
    fields: _fields,
    enableImageTypes: cardImages,
    imageTypeLimit: 1,
    enableTotalRecordCount: false,
  )).items;

  Future<List<BaseItemDto>> _getEntries(String playlistId) async => (await _client.playlist.getPlaylistItems(
    playlistId: playlistId,
    limit: shelfLimit,
    fields: _fields,
    enableImageTypes: cardImages,
    imageTypeLimit: 1,
  )).items;

  Shelf _latest(BaseItemDto view) => Shelf(
    id: '${HomeSection.latest.name} ${view.id} ${view.name}',
    kind: ShelfKind.latest,
    view: view,
    logger: _logger,
    load: () => _client.library.getLatestMedia(
      parentId: view.id,
      limit: view.collectionType == CollectionType.music ? musicShelfLimit : shelfLimit,
      fields: _fields,
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
    ),
  );

  /// What someone left halfway.
  Future<List<BaseItemDto>> getResume(MediaType media) async => (await _client.library.getResumeItems(
    mediaTypes: [media],
    limit: shelfLimit,
    fields: _fields,
    enableImageTypes: cardImages,
    imageTypeLimit: 1,
    enableTotalRecordCount: false,
  )).items;

  Future<List<BaseItemDto>> _getKeepWatching() async {
    final [started, nextUp, watched] = await Future.wait([
      getResume(MediaType.video),
      getNextUp(),
      _source.getLastEpisodes(),
    ]);
    return keepWatching(started: started, nextUp: nextUp, watched: watched);
  }

  /// The next episode of each series someone is in, by their own settings.
  Future<List<BaseItemDto>> getNextUp() async {
    final days = _preferences.nextUpDays.value;
    final result = await _client.show.getNextUp(
      limit: nextUpLimit,
      nextUpDateCutoff: days == 0 ? null : _liveTv.now().subtract(Duration(days: days)),
      enableRewatching: _preferences.isRewatching.value,
      enableResumable: false,
      fields: _fields,
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
    );
    return result.items;
  }

  Future<List<BaseItemDto>> _getOnNow() async => (await _client.liveTv.getRecommendedPrograms(
    isAiring: true,
    limit: nextUpLimit,
    fields: const [ItemFields.channelInfo, ItemFields.overview],
    enableImageTypes: cardImages,
    imageTypeLimit: 1,
    enableTotalRecordCount: false,
  )).items;
}
