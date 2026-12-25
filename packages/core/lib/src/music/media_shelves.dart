import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/audiobooks.dart';
import '../constants.dart';
import '../library/library.dart';
import '../library/library_change.dart';
import '../library/name_groups.dart';
import '../library/plain_names.dart';
import '../once.dart';
import '../ports.dart';
import 'media_entry.dart';
import 'media_videos.dart';

/// The lists of a [MediaTree] that can be long. Their names are part of the IDs in it, which a car keeps.
enum MediaShelf {
  albums,
  artists,
  genres,
  playlists,
  films,
  series,
  videos,
  channels,
  books,
  favoriteAlbums,
  favoriteArtists,
  favoritePlaylists,
  favoriteSongs;

  /// Whether what someone plays and likes changes nothing in it.
  bool get _isForEveryone => index <= channels.index;
}

/// Everything of a kind, by name. Each list is asked for once and then kept for a while, because someone who looks for
/// a name comes back to it for every letter.
class MediaShelves {
  MediaShelves({
    required JellyfinClient client,
    required Library library,
    required MediaVideos videos,
    required Logger logger,
    required DateTime Function() now,
  }) : _client = client,
       _library = library,
       _videos = videos,
       _logger = logger,
       _now = now {
    library.revision.listen((_) => _drop(library.change));
  }

  final JellyfinClient _client;
  final Library _library;
  final MediaVideos _videos;
  final Logger _logger;
  final DateTime Function() _now;
  late final _books = _Fresh(_loadBooks, now: _now);

  /// The files of all books. Null as long as nobody knows which those are.
  List<BaseItemDto>? _bookFiles;
  late final _libraries = _Fresh(
    () async => [
      for (final view in await _library.getViews())
        if (view.collectionType == CollectionType.music) view.id!,
    ],
    now: _now,
  );
  late final _places = _Fresh(_videos.findPlaces, now: _now);

  /// What is on changes.
  late final _channels = _Fresh(_videos.getChannels, now: _now, life: mediaRecentsRest);
  late final _favoriteChannels = _Fresh(_videos.getFavoriteChannels, now: _now, life: mediaRecentsRest);
  late final _titles = {
    for (final shelf in MediaShelf.values)
      shelf: _Fresh(
        () => _load(shelf),
        now: _now,
        life: shelf == MediaShelf.channels ? mediaRecentsRest : mediaListLife,
      ),
  };

  Future<List<MediaTitle>> get(MediaShelf shelf) => _titles[shelf]!.get();

  Future<List<Audiobook>> getBooks() => _books.get();

  Future<MediaVideoPlaces> getPlaces() => _places.get();

  Future<List<BaseItemDto>> getChannels() => _ifAllowed(_channels);

  /// For a place that holds other things as well.
  Future<List<BaseItemDto>> findChannels() => _tryFor(_channels);

  Future<List<BaseItemDto>> findFavoriteChannels() => _tryFor(_favoriteChannels);

  /// What stands beside the [channels] neither waits long for them nor goes missing with them.
  Future<List<BaseItemDto>> _tryFor(_Fresh<List<BaseItemDto>> channels) async {
    try {
      return await _ifAllowed(channels).timeout(mediaChannelWait);
    } on Exception catch (error) {
      _logger.debug('No channels beside other things: $error');
      return const [];
    }
  }

  /// None for whoever may not watch any. The server would say so in anger.
  Future<List<BaseItemDto>> _ifAllowed(_Fresh<List<BaseItemDto>> channels) async =>
      (await getPlaces()).hasLiveTv ? await channels.get() : const [];

  Future<List<Audiobook>> _loadBooks() async {
    final books = await Audiobooks(client: _client).getAll();
    _bookFiles = [for (final book in books) ...book.files];
    return books;
  }

  /// The same list cut into parts that fit in one place.
  Future<List<NameGroup<MediaTitle>>> getGroups(MediaShelf shelf) async {
    final titles = await get(shelf);
    return groupByName(
      // These come by their numbers.
      shelf == MediaShelf.channels ? _sort(titles) : titles,
      nameOf: (title) => title.sortName ?? title.name,
      limit: mediaListLimit,
    );
  }

  /// Someone listened to a book, so it is not where it was.
  void dropBooks() {
    _books.drop();
    _titles[MediaShelf.books]!.drop();
  }

  void _drop(LibraryChange change) {
    final files = _bookFiles;
    // There can be thousands, and every song that ends is a change as well.
    if (files == null || change.isContent || change.isAbout(files)) {
      dropBooks();
    }
    if (change.isContent) {
      _libraries.drop();
      _places.drop();
      _channels.drop();
      _favoriteChannels.drop();
    }
    for (final MapEntry(key: shelf, value: titles) in _titles.entries) {
      if (change.isContent || !shelf._isForEveryone) {
        titles.drop();
      }
    }
  }

  Future<List<MediaTitle>> _load(MediaShelf shelf) async => switch (shelf) {
    MediaShelf.books => [
      for (final book in await _books.get())
        MediaTitle.of(book.first, playedAt: book.playedAt, progress: book.progress),
    ],
    MediaShelf.genres => await _loadGenres(),
    MediaShelf.artists => await _loadArtists(isFavorite: false),
    MediaShelf.favoriteArtists => await _loadArtists(isFavorite: true),
    MediaShelf.albums => await _loadItems(const [BaseItemKind.musicAlbum]),
    MediaShelf.playlists => await _loadItems(const [BaseItemKind.playlist]),
    MediaShelf.films => await _loadItems(const [BaseItemKind.movie]),
    MediaShelf.series => await _loadItems(const [BaseItemKind.series]),
    MediaShelf.videos => await _loadItems(MediaVideos.looseVideos),
    MediaShelf.channels => [for (final channel in await getChannels()) MediaTitle.of(channel)],
    MediaShelf.favoriteAlbums => await _loadItems(const [BaseItemKind.musicAlbum], isFavorite: true),
    MediaShelf.favoritePlaylists => await _loadItems(const [BaseItemKind.playlist], isFavorite: true),
    MediaShelf.favoriteSongs => await _loadItems(const [BaseItemKind.audio], isFavorite: true),
  };

  Future<List<MediaTitle>> _loadItems(List<BaseItemKind> kinds, {bool isFavorite = false}) async {
    // A song is sorted by its number on the album.
    final isSong = kinds.contains(BaseItemKind.audio);
    final items = (await _client.library.getItems(
      recursive: true,
      includeItemTypes: kinds,
      // Those of films are kept in the same place.
      mediaTypes: kinds.contains(BaseItemKind.playlist) ? const [MediaType.audio] : null,
      filters: isFavorite ? const [ItemFilter.isFavorite] : null,
      sortBy: [if (isSong) ItemSortBy.name else ItemSortBy.sortName],
      fields: isSong ? null : const [ItemFields.sortName],
      enableUserData: false,
      enableImageTypes: const [ImageType.primary],
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
      limit: longListLimit,
    )).items;
    return [for (final item in items) MediaTitle.of(item)];
  }

  Future<List<MediaTitle>> _loadArtists({required bool isFavorite}) async {
    // Guests have no albums here, but may be liked.
    final get = isFavorite ? _client.artist.getArtists : _client.artist.getAlbumArtists;
    final artists = await _askLibraries(
      (id) => get(
        parentId: id,
        isFavorite: isFavorite ? true : null,
        fields: const [ItemFields.sortName],
        enableUserData: false,
        enableImageTypes: const [ImageType.primary],
        imageTypeLimit: 1,
        enableTotalRecordCount: false,
        limit: longListLimit,
      ),
    );
    return _sort([for (final artist in artists) MediaTitle.of(artist)]);
  }

  Future<List<MediaTitle>> _loadGenres() async {
    final genres = await _askLibraries(
      (id) => _client.genre.getGenres(parentId: id, enableImages: false, enableTotalRecordCount: false),
    );
    return _sort([
      for (final genre in genres) MediaTitle(id: genre.id!, type: BaseItemKind.musicGenre, name: genre.name ?? ''),
    ]);
  }

  /// Those who made music here and whose name holds [words].
  Future<List<BaseItemDto>> findArtists(String words) => _askLibraries(
    (id) => _client.artist.getArtists(
      parentId: id,
      searchTerm: words,
      enableImageTypes: const [ImageType.primary],
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
      limit: mediaSearchLimit,
    ),
  );

  /// Library by library, because asked for everything, the server leaves out some genres and names the writers of
  /// audiobooks among the artists.
  Future<List<BaseItemDto>> _askLibraries(Future<BaseItemDtoQueryResult> Function(String libraryId) ask) async {
    final answers = await Future.wait((await _libraries.get()).map(ask));
    final found = {
      for (final answer in answers)
        for (final item in answer.items) item.id: item,
    };
    return [...found.values];
  }

  static List<MediaTitle> _sort(List<MediaTitle> titles) =>
      titles..sort((a, b) => plainName(a.sortName ?? a.name).compareTo(plainName(b.sortName ?? b.name)));
}

/// An answer that is good for a while.
class _Fresh<T> {
  _Fresh(this._ask, {required DateTime Function() now, Duration life = mediaListLife}) : _now = now, _life = life;

  final Future<T> Function() _ask;
  final Duration _life;
  final DateTime Function() _now;
  (Once<T> answer, DateTime askedAt)? _known;

  Future<T> get() {
    final now = _now();
    if (_known case (final answer, final askedAt) when now.difference(askedAt) < _life) {
      return answer.get();
    }

    final answer = Once(_ask);
    _known = (answer, now);
    return answer.get();
  }

  void drop() => _known = null;
}
