import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../downloads/here_groups.dart';
import '../downloads/person_downloads.dart';
import '../once.dart';
import '../ports.dart';
import '../words.dart';
import 'item_query.dart';
import 'item_source.dart';
import 'shelf.dart';

/// What can be found, in the order it is shown in. What stands together shares a row.
const _rows = [
  [BaseItemKind.movie],
  [BaseItemKind.series],
  [BaseItemKind.episode],
  [BaseItemKind.person],
  [BaseItemKind.studio],
  [BaseItemKind.playlist],
  [BaseItemKind.musicArtist],
  [BaseItemKind.musicAlbum],
  [BaseItemKind.audio],
  [BaseItemKind.video, BaseItemKind.musicVideo],
  [BaseItemKind.liveTvProgram],
  [BaseItemKind.liveTvChannel],
  [BaseItemKind.photoAlbum],
  [BaseItemKind.photo],
  [BaseItemKind.audioBook],
  [BaseItemKind.book],
  [BaseItemKind.boxSet],
];

/// What has no library of its own, so that every search looks for it.
const _everywhere = [BaseItemKind.person, BaseItemKind.studio];

const _suggested = [BaseItemKind.movie, BaseItemKind.series, BaseItemKind.musicArtist];

/// The ID of a library that stands for what is on this device, for whoever wants to search in that.
const hereLibraryId = 'here';

/// Finds things by name, in everything or in one [library]. With [here] that is what is on this device, and nobody has to
/// be asked.
class Search {
  Search({
    required JellyfinClient client,
    required Logger logger,
    required DateTime Function() now,
    this.library,
    this.here,
    this.beyond,
  }) : _client = client,
       _logger = logger,
       _now = now,
       // Titles are told apart by their number elsewhere.
       _source = ItemSource(client, fields: [...cardFields, if (beyond != null) ItemFields.providerIds]);

  final BaseItemDto? library;
  final PersonDownloads? here;

  /// The row for what the library does not have, below what it has.
  final Shelf? Function(String term, List<Shelf> above)? beyond;
  final JellyfinClient _client;
  final Logger _logger;
  final DateTime Function() _now;
  final ItemSource _source;
  late final _kinds = Once(_findKinds);

  /// Something to pick without typing: favourites first, then whatever comes up.
  Future<List<Shelf>> getSuggestions() async {
    if (here case final PersonDownloads here) {
      return [
        Shelf.of(
          [...groupTitles(here).map((group) => group.item).take(shelfLimit)],
          id: 'suggestions here',
          kind: ShelfKind.suggestions,
        ),
      ];
    }

    final kinds = await _getKinds();
    final suggested = [..._suggested.where(kinds.contains)];
    return [
      if (suggested.isNotEmpty)
        Shelf(
          id: 'suggestions',
          kind: ShelfKind.suggestions,
          logger: _logger,
          load: _source.keep(() => _suggest(suggested)),
        ),
    ];
  }

  Future<List<BaseItemDto>> _suggest(List<BaseItemKind> kinds) async => (await _client.library.getItems(
    parentId: library?.id,
    recursive: true,
    includeItemTypes: kinds,
    sortBy: const [ItemSortBy.isFavoriteOrLiked, ItemSortBy.random],
    sortOrder: const [SortOrder.descending, SortOrder.ascending],
    fields: cardFields,
    enableImageTypes: cardImages,
    imageTypeLimit: 1,
    limit: shelfLimit,
    enableTotalRecordCount: false,
  )).items;

  /// Nothing else has channels, and Jellyfin 10.11 finds none of them inside of Live TV.
  String? get _parentId => library?.collectionType == CollectionType.livetv ? null : library?.id;

  /// A row for each kind that a library here can hold.
  Future<List<Shelf>> find(String term) async {
    if (here case final PersonDownloads here) {
      return _findHere(here, term);
    }

    final kinds = await _getKinds();
    final rows = [
      for (final row in _rows)
        if ([...row.where(kinds.contains)] case final List<BaseItemKind> found when found.isNotEmpty)
          _row(term, ItemQuery(term: term, kinds: found, parentId: _parentId)),
    ];
    return [...rows, ?beyond?.call(term, rows)];
  }

  /// Titles, and what they belong to.
  List<Shelf> _findHere(PersonDownloads here, String term) {
    final found = [
      for (final item in {for (final group in groupTitles(here)) group.item, ...here.parents, ...here.titles})
        if (hasWords([
          ?item.name,
          ?item.seriesName,
          ?item.album,
          for (final artist in item.artistItems) ?artist.name,
        ], term))
          item,
    ];
    final seen = <String>{};
    final items = [...found.where((item) => seen.add(item.id!))];
    return [
      for (final row in _rows)
        if ([...items.where((item) => row.contains(item.type))] case final List<BaseItemDto> some when some.isNotEmpty)
          Shelf(
            id: ['here', row.first.value, term].join(' '),
            kind: ShelfKind.itemKind,
            logger: _logger,
            all: ItemQuery(term: term, kinds: row),
            load: () async => some,
          ),
    ];
  }

  Shelf _row(String term, ItemQuery query) {
    final isProgramme = query.kinds.contains(BaseItemKind.liveTvProgram);
    return Shelf(
      // Rows with the same ID keep what they show.
      id: [query.kinds.first.value, term, ?library?.id].join(' '),
      kind: ShelfKind.itemKind,
      logger: _logger,
      all: query,
      // The whole list would have every showing of every programme.
      limit: isProgramme ? null : searchLimit,
      load: isProgramme ? () => _getProgrammes(term) : () => _source.getFirst(query, limit: searchLimit),
    );
  }

  /// Without an answer it looks for everything, and asks again next time.
  Future<Set<BaseItemKind>> _getKinds() async {
    try {
      return await _kinds.get();
    } on Exception catch (error, stack) {
      _logger.error('Could not get the libraries to search', error, stack);
      return {for (final row in _rows) ...row};
    }
  }

  Future<Set<BaseItemKind>> _findKinds() async {
    if (library case final BaseItemDto library) {
      return _kindsIn(library);
    }

    // Someone who took a library off the screen may still look for what is in it.
    final views = await _client.userView.getUserViews(includeHidden: true);
    return {..._everywhere, for (final view in views.items) ..._kindsIn(view)};
  }

  static Set<BaseItemKind> _kindsIn(BaseItemDto view) => switch (view.collectionType) {
    CollectionType.movies => const {BaseItemKind.movie},
    CollectionType.tvshows => const {BaseItemKind.series, BaseItemKind.episode},
    CollectionType.boxsets => const {BaseItemKind.boxSet},
    CollectionType.playlists => const {BaseItemKind.playlist},
    CollectionType.music => const {BaseItemKind.musicArtist, BaseItemKind.musicAlbum, BaseItemKind.audio},
    CollectionType.musicvideos => const {BaseItemKind.musicVideo},
    CollectionType.homevideos ||
    CollectionType.photos => const {BaseItemKind.video, BaseItemKind.photoAlbum, BaseItemKind.photo},
    CollectionType.books => const {BaseItemKind.book, BaseItemKind.audioBook},
    CollectionType.livetv => const {BaseItemKind.liveTvProgram, BaseItemKind.liveTvChannel},
    _ => const {BaseItemKind.movie, BaseItemKind.series, BaseItemKind.episode, BaseItemKind.video},
  };

  /// The guide knows every showing on its own, so this keeps only the next one of each programme.
  Future<List<BaseItemDto>> _getProgrammes(String term) async {
    final showings = await _client.library.getItems(
      searchTerm: term,
      recursive: true,
      includeItemTypes: const [BaseItemKind.liveTvProgram],
      fields: const [ItemFields.channelInfo],
      enableImageTypes: cardImages,
      imageTypeLimit: 1,
      limit: showingLimit,
      enableTotalRecordCount: false,
    );
    final now = _now();
    final next = <String?, BaseItemDto>{};
    for (final showing in showings.items) {
      final (start, end) = (showing.startDate, showing.endDate);
      if (start == null || end == null || !end.isAfter(now)) {
        continue;
      }

      final known = next[showing.name];
      if (known == null || start.isBefore(known.startDate!)) {
        next[showing.name] = showing;
      }
    }
    return [...next.values.take(searchLimit)];
  }
}
