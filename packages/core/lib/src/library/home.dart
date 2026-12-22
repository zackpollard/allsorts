import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../observable.dart';
import '../ports.dart';
import '../preferences.dart';
import 'item_source.dart';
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
/// Lives as long as the session, so that going back to it shows at once what was there.
class Home {
  Home({
    required JellyfinClient client,
    required Library library,
    required Profile profile,
    required PersonPreferences preferences,
    required Logger logger,
    DateTime Function()? now,
  }) : _client = client,
       _library = library,
       _profile = profile,
       _preferences = preferences,
       _logger = logger,
       _now = now ?? DateTime.now {
    library.revision.listen((_) => _onChange());
    _arrangement = _describe(profile.user.value);
    profile.user.listen(_onPerson);
    for (final slot in slots) {
      slot.listen((_) => _arrangeSoon());
    }
    for (final setting in [preferences.nextUpDays, preferences.isRewatching]) {
      setting.listen((_) => _reload(ShelfKind.nextUp));
    }
  }

  final JellyfinClient _client;
  final Library _library;
  final Profile _profile;
  final PersonPreferences _preferences;
  final Logger _logger;
  final DateTime Function() _now;
  final shelves = Shelves();

  /// Changes when there may be other libraries, or in another order.
  final viewsRevision = Observable(0);

  /// What each row holds, from the top.
  late final List<Observable<String>> slots = [
    for (final (index, section) in HomeSection.defaults.indexed)
      _profile.custom('homesection$index', initial: section.stored),
  ];

  List<BaseItemDto>? _views;
  String? _arrangement;
  bool _isDue = false;

  /// What a stored value stands for. Old versions wrote `folders` for the first default.
  static HomeSection sectionAt(int slot, String stored) =>
      HomeSection.values.where((section) => section.stored == stored).firstOrNull ?? HomeSection.defaults[slot];

  /// Puts something in a row. If it was in another one, the two change places.
  void place(int slot, HomeSection section) {
    final before = slots[slot].value;
    for (final (index, other) in slots.indexed) {
      if (index != slot && section != HomeSection.none && sectionAt(index, other.value) == section) {
        other.value = before;
      }
    }
    slots[slot].value = section.stored;
  }

  /// Shows rows for these libraries, once it is known which rows.
  Future<void> show(List<BaseItemDto> views) async {
    await _profile.load();
    _views = views;
    _arrange();
  }

  /// Programmes end while nobody touches anything.
  void renewProgrammes() {
    final isOver = shelves.visible.value
        ?.where((shelf) => shelf.kind == ShelfKind.onNow)
        .expand((shelf) => shelf.items.value ?? const <BaseItemDto>[])
        .any((program) => program.endDate?.isBefore(_now()) ?? false);
    if (isOver ?? false) {
      _reload(ShelfKind.onNow);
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
      _arrange();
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

  void _reload(ShelfKind kind) {
    for (final shelf in shelves.visible.value ?? const <Shelf>[]) {
      if (shelf.kind == kind) {
        shelf.load();
      }
    }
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
    final sections = {for (final (index, slot) in slots.indexed) sectionAt(index, slot.value)};
    shelves.show([for (final section in sections) ..._shelvesFor(section, views)]);
  }

  List<Shelf> _shelvesFor(HomeSection section, List<BaseItemDto> views) => switch (section) {
    HomeSection.none => const [],
    _ when section.isLiveTv && !(_profile.policy?.enableLiveTvAccess ?? false) => const [],
    HomeSection.libraries || HomeSection.libraryButtons => [Shelf.of(views, id: section.name, kind: section.kind!)],
    HomeSection.latest => [
      for (final view in views)
        if (_hasLatest(view)) _latest(view),
    ],
    HomeSection.continueWatching => [_shelf(section, () => _getResume(MediaType.video))],
    HomeSection.continueListening => [_shelf(section, () => _getResume(MediaType.audio))],
    HomeSection.continueReading => [_shelf(section, () => _getResume(MediaType.book))],
    HomeSection.onNow => [_shelf(section, _getOnNow)],
    HomeSection.nextUp => [_shelf(section, _getNextUp)],
    HomeSection.recordings => [_shelf(section, _getRecordings)],
  };

  bool _hasLatest(BaseItemDto view) {
    final excluded = _profile.user.value?.configuration?.latestItemsExcludes ?? const [];
    return hasNews(view) && !excluded.any((id) => id.replaceAll('-', '') == view.id);
  }

  Shelf _shelf(HomeSection section, Future<List<BaseItemDto>> Function() load) =>
      Shelf(id: section.name, kind: section.kind!, load: load, logger: _logger);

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

  Future<List<BaseItemDto>> _getResume(MediaType media) async => (await _client.library.getResumeItems(
    mediaTypes: [media],
    limit: shelfLimit,
    fields: _fields,
    enableImageTypes: cardImages,
    imageTypeLimit: 1,
    enableTotalRecordCount: false,
  )).items;

  Future<List<BaseItemDto>> _getNextUp() async {
    final days = _preferences.nextUpDays.value;
    final result = await _client.show.getNextUp(
      limit: nextUpLimit,
      nextUpDateCutoff: days == 0 ? null : _now().subtract(Duration(days: days)),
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

  Future<List<BaseItemDto>> _getRecordings() async => (await _client.liveTv.getRecordings(
    isInProgress: true,
    limit: shelfLimit,
    fields: const [ItemFields.channelInfo, ItemFields.overview],
    enableImageTypes: cardImages,
    imageTypeLimit: 1,
    enableTotalRecordCount: false,
  )).items;
}
