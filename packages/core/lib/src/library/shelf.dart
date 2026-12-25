import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../live_tv/programme_query.dart';
import '../observable.dart';
import '../ports.dart';
import '../same_json.dart';
import 'item_query.dart';
import 'library_change.dart';
import 'paged_list.dart';

/// What a row is about, for its title and the shape of its cards.
enum ShelfKind {
  libraries,
  libraryButtons,
  continueWatching,
  continueListening,
  continueReading,

  /// Continue watching and Next up in one.
  keepWatching,
  onNow,
  programmes,
  nextUp,
  latest,
  recordings,
  recorded,
  recordingFolders,
  playedOften,
  playedLast,
  becauseWatched,
  becauseLiked,
  directedBy,
  starring,
  suggestions,
  genre,

  /// What someone put on their home screen. [Shelf.subject] says what it is.
  pinned,
  day,

  /// All of one kind, such as films. [Shelf.all] says which.
  itemKind,

  // What there is besides the library.
  notInLibrary,
  waitingRequests,
  ownRequests,
  trending,
  popularFilms,
  upcomingFilms,
  filmGenres,
  studios,
  popularSeries,
  upcomingSeries,
  seriesGenres,
  networks,

  /// One that whoever runs the service for requests made. [Shelf.name] is its title.
  outsideRow,
}

/// A row of items that loads by itself.
class Shelf {
  Shelf({
    required this.id,
    required this.kind,
    required Future<List<BaseItemDto>> Function() load,
    required Logger logger,
    this.name,
    this.view,
    this.subject,
    this.all,
    this.whole,
    this.programmes,
    this.limit,
    this.day,
    this.isLazy = false,
  }) : _load = load,
       _logger = logger,
       _given = null;

  /// For items that someone else keeps up to date.
  Shelf.of(List<BaseItemDto> items, {required this.id, required this.kind})
    : _load = null,
      _logger = null,
      _given = items,
      name = null,
      day = null,
      view = null,
      subject = null,
      all = null,
      whole = null,
      programmes = null,
      limit = null,
      isLazy = false;

  /// May hold what someone searched for, so it never gets into a report.
  final String id;
  final ShelfKind kind;

  /// A person, film or genre to name in the title.
  final String? name;

  /// The library it belongs to.
  final BaseItemDto? view;

  /// The genre, collection or playlist that everything in it belongs to.
  final BaseItemDto? subject;

  /// The whole list this row shows the start of.
  final ItemQuery? all;

  /// The same for titles that are not from our library.
  final PagedList<BaseItemDto> Function()? whole;

  /// The list of programmes this row shows the start of.
  final ProgrammeShelf? programmes;

  /// The most it shows of the whole list.
  final int? limit;

  /// The day everything in it is from, for one of [ShelfKind.day].
  final DateTime? day;

  /// Sure to have something in it, so it takes its place first and loads when someone gets there.
  final bool isLazy;

  final Future<List<BaseItemDto>> Function()? _load;
  final Logger? _logger;
  final List<BaseItemDto>? _given;

  /// Null until the first answer. Stays as it is while loading again, and when that fails.
  /// A lazy row that fails keeps its place, because the remote may be on it.
  late final items = Observable<List<BaseItemDto>?>(_given);

  /// Whether there may be more than what is here.
  bool get hasMore => limit != null && (items.value?.length ?? 0) >= limit!;

  /// Why the last answer never came.
  final failure = Observable<Exception?>(null);
  Future<void>? _loading;
  bool _isLoading = false;
  int _attempt = 0;

  /// Loads once.
  Future<void> ensure() => _loading ??= load();

  Future<void> load() => _loading = _attemptLoad(++_attempt);

  /// Loads again after a failure. Someone impatient does not make it start over.
  Future<void> retry() => _isLoading ? _loading! : load();

  Future<void> _attemptLoad(int attempt) async {
    if (_load == null) {
      return;
    }

    _isLoading = true;
    try {
      final loaded = await _load();
      if (attempt == _attempt) {
        failure.value = null;
        if (!_isKnown(loaded)) {
          items.value = loaded;
        }
      }
    } on Exception catch (error, stack) {
      if (attempt != _attempt) {
        return;
      }

      _logger!.error('Shelf ${kind.name} failed', error, stack);
      failure.value = error;
      if (!isLazy) {
        items.value ??= const [];
      }
    } finally {
      if (attempt == _attempt) {
        _isLoading = false;
      }
    }
  }

  /// Whether this is what the row shows already. Then its cards need not be built again.
  bool _isKnown(List<BaseItemDto> loaded) {
    // How far a request is stands beside its card, not in it.
    if (kind == ShelfKind.waitingRequests || kind == ShelfKind.ownRequests) {
      return false;
    }

    final shown = items.value;
    return shown != null &&
        shown.length == loaded.length &&
        shown.indexed.every((entry) => isSameJson(entry.$2.json, loaded[entry.$1].json));
  }

  /// Loads again. A row nobody has got to yet has nothing to renew.
  Future<void> renew() async {
    if (_loading != null) {
      await load();
    }
  }

  /// Loads again when the change could show here.
  Future<void> refresh(LibraryChange change) async {
    if (_isConcernedBy(change)) {
      await renew();
    }
  }

  /// Whether it holds what is on TV, which moves on while nobody touches anything.
  bool get isOnAir => switch (kind) {
    ShelfKind.onNow || ShelfKind.programmes || ShelfKind.recordings => true,
    _ => false,
  };

  /// Whether something in it was on TV when it loaded, and no longer is.
  bool isOutdatedAt(DateTime now) =>
      isOnAir && (items.value?.any((item) => item.endDate?.isBefore(now) ?? false) ?? false);

  bool _isConcernedBy(LibraryChange change) {
    final isShown = change.isAbout(items.value ?? const []);
    return switch (kind) {
      ShelfKind.libraries || ShelfKind.libraryButtons => false,
      ShelfKind.onNow || ShelfKind.programmes => change.isAnything,
      ShelfKind.latest => isShown || change.isIn(view!),
      ShelfKind.genre ||
      ShelfKind.suggestions ||
      ShelfKind.becauseWatched ||
      ShelfKind.becauseLiked ||
      ShelfKind.directedBy ||
      ShelfKind.starring => isShown,
      ShelfKind.itemKind when !all!.filters.contains(ItemFilter.isFavorite) => isShown || change.isContent,
      ShelfKind.recordings || ShelfKind.recorded || ShelfKind.day || ShelfKind.pinned => isShown || change.isContent,
      ShelfKind.recordingFolders => change.isContent,
      ShelfKind.notInLibrary ||
      ShelfKind.waitingRequests ||
      ShelfKind.ownRequests ||
      ShelfKind.trending ||
      ShelfKind.popularFilms ||
      ShelfKind.upcomingFilms ||
      ShelfKind.filmGenres ||
      ShelfKind.studios ||
      ShelfKind.popularSeries ||
      ShelfKind.upcomingSeries ||
      ShelfKind.seriesGenres ||
      ShelfKind.networks ||
      ShelfKind.outsideRow => false,
      // Anything watched or marked could belong here now.
      _ => true,
    };
  }
}

/// The one thing that someone most likely goes on with, and the row it is the first of. Both null when there is none.
typedef ShelfLead = ({Shelf? shelf, BaseItemDto? item});

/// Rows under each other. Those that turn out empty are left out.
class Shelves {
  static const ShelfLead _noLead = (shelf: null, item: null);

  List<Shelf> _all = const [];
  List<void Function()> _stops = const [];
  LibraryChange? _noted;
  var _answer = Completer<void>();

  /// Null until there is something to show, or nothing to wait for.
  final visible = Observable<List<Shelf>?>(null);

  /// For a page that begins with it. Null while a row may still answer with something that comes before it.
  final lead = Observable<ShelfLead?>(null);

  /// Waits until [visible] is about the rows that came last, and not about those before them.
  Future<void> get answer => _answer.future;

  /// Set when nothing at all could be loaded. Rows that still have something from before are not nothing.
  Exception? get failure => _all.every((shelf) => shelf.failure.value != null && (shelf.items.value?.isEmpty ?? true))
      ? _all.firstOrNull?.failure.value
      : null;

  /// Why not a single row that asked got its last answer, whatever they still have.
  Exception? get outage {
    final asked = _all.where((shelf) => shelf._loading != null);
    return asked.every((shelf) => shelf.failure.value != null) ? asked.firstOrNull?.failure.value : null;
  }

  /// Rows that were here before stay as they are, apart from items given with them.
  void show(List<Shelf> shelves) {
    final known = {for (final shelf in _all) shelf.id: shelf};
    dispose();
    _all = [for (final shelf in shelves) _keep(known[shelf.id], shelf)];
    if (_answer.isCompleted) {
      _answer = Completer();
    }
    _stops = [
      for (final shelf in _all) ...[shelf.items.listen((_) => _update()), shelf.failure.listen((_) => _update())],
    ];
    unawaited(ensure());
    _update();
  }

  static Shelf _keep(Shelf? old, Shelf newer) {
    if (old == null || newer._given == null) {
      return old ?? newer;
    }

    return old..items.value = newer._given;
  }

  /// Waits until every row has had its first answer, apart from the lazy ones.
  Future<void> ensure() => Future.wait([
    for (final shelf in _all)
      if (!shelf.isLazy) shelf.ensure(),
  ]);

  Future<void> load() => Future.wait([for (final shelf in _all) shelf.load()]);

  Future<void> renew() => Future.wait([for (final shelf in _all) shelf.renew()]);

  Future<void> refresh(LibraryChange change) => Future.wait([for (final shelf in _all) shelf.refresh(change)]);

  /// Remembers a change until [catchUp], for as long as nobody sees the rows.
  void note(LibraryChange change) => _noted = switch (_noted) {
    final LibraryChange before => before + change,
    null => change,
  };

  /// Loads once what all the changes since the last time could show in.
  Future<void> catchUp() async {
    if (_noted case final LibraryChange change) {
      _noted = null;
      await refresh(change);
    }
  }

  /// Loads what is missing or out of date because the server could not be reached.
  Future<void> retry() => Future.wait([
    for (final shelf in _all)
      if (shelf.failure.value is ServerUnreachable) shelf.retry(),
  ]);

  /// Loads all rows of some kinds again, also those that are left out for being empty.
  Future<void> reload(Set<ShelfKind> kinds) => Future.wait([
    for (final shelf in _all)
      if (kinds.contains(shelf.kind)) shelf.load(),
  ]);

  /// Programmes end while nobody touches anything.
  Future<void> renewProgrammes(DateTime now) => Future.wait([
    for (final shelf in _all)
      // One that is on its way already brings what is on now.
      if (shelf.isOutdatedAt(now)) shelf.retry(),
  ]);

  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _stops = const [];
  }

  /// Where to look for the [lead]: what was begun, what comes next, and the newest film.
  static final _leading = <bool Function(Shelf shelf)>[
    (shelf) => shelf.kind == ShelfKind.continueWatching || shelf.kind == ShelfKind.keepWatching,
    (shelf) => shelf.kind == ShelfKind.nextUp,
    (shelf) => shelf.kind == ShelfKind.latest && shelf.view?.collectionType == CollectionType.movies,
  ];

  ShelfLead? _findLead() {
    for (final shelf in _leading.expand((isLeading) => _all.where(isLeading))) {
      switch (shelf.items.value) {
        case null:
          return null;
        case [final first, ...]:
          return (shelf: shelf, item: first);
        case _:
          continue;
      }
    }
    return _noLead;
  }

  /// A row waits for those above it, so that nothing on screen moves down.
  void _update() {
    lead.value = _findLead();
    final ready = _all.takeWhile((shelf) => shelf.isLazy || shelf.items.value != null).toList();
    // One message says more than the same one in every row that keeps its place.
    final filled = [if (failure == null) ...ready.where((shelf) => shelf.items.value?.isNotEmpty ?? true)];
    final shown = visible.value;
    if (filled.isEmpty && ready.length < _all.length) {
      // What is about to come takes the place of nothing.
      if (shown != null && shown.isEmpty) {
        visible.value = null;
      }
      return;
    }

    final isSame =
        shown != null && shown.length == filled.length && filled.indexed.every((at) => shown[at.$1] == at.$2);
    if (!isSame || filled.isEmpty) {
      visible.value = filled;
    }
    if (!_answer.isCompleted) {
      _answer.complete();
    }
  }
}
