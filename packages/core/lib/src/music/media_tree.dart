import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/audiobooks.dart';
import '../constants.dart';
import '../library/artwork.dart';
import '../library/item_facts.dart';
import '../library/item_filters.dart';
import '../library/library.dart';
import '../library/name_groups.dart';
import '../playback/chapters.dart';
import '../playback/comeback.dart';
import '../playback/play_queue.dart';
import '../playback/video_extras.dart';
import '../ports.dart';
import '../same_json.dart';
import 'media_entry.dart';
import 'media_memory.dart';
import 'media_search.dart';
import 'media_shelves.dart';
import 'media_videos.dart';
import 'music.dart';
import 'music_facts.dart';
import 'music_query.dart';

/// What there is to listen to on this device, for a [MediaTree] that has to do without the server.
abstract interface class MediaOnDevice {
  /// Albums, playlists, books and songs, in the order to show them in.
  Future<List<BaseItemDto>> getTitles();

  /// What plays for one of them.
  Future<List<BaseItemDto>> getSongs(String id);
}

/// Music, audiobooks and the sound of videos as places to open and things to play, for a car or anything else that draws
/// them itself. What may be in it is little, because people look at it while they drive: four places at the top, three
/// levels below them, and no more than [mediaListLimit] entries in one place.
///
/// Every entry has an ID that says what it is, and nothing else has to be known to open or play it. So one that
/// a car has kept for a week still works.
class MediaTree {
  MediaTree({
    required JellyfinClient client,
    required Library library,
    required Music music,
    required MediaVideos videos,
    required MediaMemory memory,
    required String Function(MediaWord word) say,
    required Logger logger,
    required DateTime Function() now,
    MediaOnDevice? onDevice,
  }) : _client = client,
       _library = library,
       _music = music,
       _videos = videos,
       _memory = memory,
       _say = say,
       _logger = logger,
       _now = now,
       _onDevice = onDevice,
       _heard = memory.last.value {
    memory.last.listen(_onHeard);
  }

  /// Goes on where someone stopped. Whoever still has a queue with something in it should only unpause that.
  static const goOn = 'play/goOn';

  static const _names = {
    BaseItemKind.musicAlbum: 'album',
    BaseItemKind.musicArtist: 'artist',
    BaseItemKind.musicGenre: 'genre',
    BaseItemKind.playlist: 'playlist',
    BaseItemKind.audioBook: 'book',
    BaseItemKind.movie: 'film',
    BaseItemKind.video: 'film',
    BaseItemKind.musicVideo: 'film',
    BaseItemKind.episode: 'episode',
    BaseItemKind.series: 'series',
    BaseItemKind.tvChannel: 'channel',
    BaseItemKind.recording: 'recording',
  };

  /// What holds nothing to look through, so it plays wherever it is.
  static const _whole = {BaseItemKind.musicAlbum, ...shownKinds};

  final JellyfinClient _client;
  final Library _library;
  final Music _music;
  final MediaVideos _videos;
  final MediaMemory _memory;
  final String Function(MediaWord word) _say;
  final Logger _logger;
  final DateTime Function() _now;
  final MediaOnDevice? _onDevice;
  late final _shelves = MediaShelves(client: _client, library: _library, videos: _videos, logger: _logger, now: _now);
  late final _search = MediaSearch(client: _client, shelves: _shelves);
  late final _extras = VideoExtras(client: _client, logger: _logger);
  final _changes = StreamController<String>.broadcast(sync: true);
  LastQueue? _heard;
  DateTime? _refreshedAt;
  bool _isServerAway = false;

  /// The IDs of places that hold something else by now, for whoever shows them.
  Stream<String> get changes => _changes.stream;

  /// Always the same four, so that they are there before the server has said a word.
  List<MediaEntry> get tabs => [
    for (final (id, word) in const [
      ('home', MediaWord.home),
      ('library', MediaWord.library),
      ('books', MediaWord.books),
      ('watch', MediaWord.watch),
    ])
      _place(id, word),
  ];

  /// What is in a place, and never nothing. Throws a [MediaException] that says why there is nothing to show.
  Future<List<MediaEntry>> open(String id) => _answer(isFromServer: _isFromServer(id), () async {
    final entries = await _open(id.split('/'));
    if (entries.isEmpty) {
      throw const MediaException(MediaProblem.nothingHere);
    }

    return [...entries.take(mediaListLimit)];
  });

  /// What to play for an entry that does not open. Throws a [MediaException] when there is nothing.
  Future<MediaPlay> play(String id) => _answer(isFromServer: _isFromServer(id), () => _play(id));

  /// All that goes by a name. Throws a [MediaException] when nothing does.
  Future<List<MediaEntry>> search(String words) => _answer(() async {
    if (words.trim().isEmpty) {
      return _openHome();
    }

    final found = await _search.find(words);
    const headings = [
      MediaWord.songs,
      MediaWord.albums,
      MediaWord.artists,
      MediaWord.playlists,
      MediaWord.books,
      MediaWord.films,
      MediaWord.series,
      MediaWord.channels,
    ];
    final entries = [
      for (final (index, items) in found.indexed)
        for (final item in items)
          _entry(MediaTitle.of(item), heading: headings[index], isPlayed: item.type == BaseItemKind.audioBook),
    ];
    if (entries.isEmpty) {
      throw const MediaException(MediaProblem.nothingFound);
    }

    return entries;
  });

  /// What to play for something that someone said. Throws a [MediaException] when nothing goes by that name.
  Future<MediaPlay> playWish(MediaWish wish) => _answer(() async {
    if (wish.isEmpty) {
      return _play(goOn);
    }

    final found = await _search.findBest(wish);
    if (found == null) {
      throw const MediaException(MediaProblem.nothingFound);
    }

    return _play(_entry(MediaTitle.of(found), isPlayed: true).id);
  });

  /// Whether an answer about [id] says that the server is there.
  static bool _isFromServer(String id) => !id.split('/').any(const {'home', 'library', 'onDevice'}.contains);

  Future<List<MediaEntry>> _open(List<String> path) async => switch (path) {
    ['home'] => await _openHome(),
    ['library'] => _openLibrary(),
    ['watch'] => await _openWatch(),
    ['channels'] => await _openShelf(
      MediaShelf.channels,
      first: [
        for (final channel
            in (await _shelves.getChannels()).where((channel) => channel.isFavorite).take(mediaRecentLimit))
          MediaTitle.of(channel),
      ],
      words: (MediaWord.favoriteChannels, MediaWord.allChannels),
    ),
    ['recordings'] => await _openRecordings(),
    ['series', final id] => await _openSeries(id),
    ['onDevice'] => await _openDevice(),
    ['favorites'] => await _openFavorites(),
    ['playlists'] => await _openShelf(
      MediaShelf.playlists,
      first: _memory.playlists,
      words: (MediaWord.lastPlayed, MediaWord.allPlaylists),
    ),
    ['books'] => await _openShelf(
      MediaShelf.books,
      first: await _getBegun(),
      words: (MediaWord.begun, MediaWord.allBooks),
    ),
    ['artist', final id] => await _openHeap(BaseItemKind.musicArtist, id),
    ['genre', final id] => await _openHeap(BaseItemKind.musicGenre, id),
    ['playlist', final id] => await _openPlaylist(id),
    ['book', final id] => await _openBook(id),
    [final name] when _findShelf(name) != null => await _openShelf(_findShelf(name)!),
    [final name, final first, final part] when _findShelf(name) != null => await _openGroup(
      _findShelf(name)!,
      Uri.decodeComponent(first),
      int.tryParse(part) ?? 1,
    ),
    _ => const [],
  };

  static MediaShelf? _findShelf(String name) => MediaShelf.values.asNameMap()[name];

  /// From what this device remembers, and corrected as soon as the server has answered.
  Future<List<MediaEntry>> _openHome() async {
    final known = _memory.recents;
    if (known == null) {
      return _listRecents(await _getRecents());
    }

    unawaited(_refresh(known));
    return _listRecents(known);
  }

  Future<void> _refresh(MediaRecents known) async {
    final now = _now();
    if (_refreshedAt != null && now.difference(_refreshedAt!) < mediaRecentsRest) {
      return;
    }

    _refreshedAt = now;
    try {
      final recents = await _answer(_getRecents);
      if (!isSameJson(recents.toJson(), known.toJson())) {
        _changes.add('home');
      }
    } on MediaException catch (error) {
      _logger.debug('What was heard last stays as it is: $error');
    }
  }

  Future<MediaRecents> _getRecents() async {
    final begun = _getBegun()..ignore();
    final [songs, liked, any, playlists] = await Future.wait([
      _getSongs(filter: ItemFilter.isPlayed, sort: ItemSortBy.datePlayed, limit: mediaHeardLimit),
      _getSongs(filter: ItemFilter.isFavorite, limit: 1),
      _getSongs(limit: 1),
      _library.getItems([for (final playlist in _memory.playlists) playlist.id]),
    ]);
    final names = {for (final playlist in playlists) playlist.id: playlist};
    final lists = [
      ..._findAlbums(songs),
      for (final MediaTitle(:id, :playedAt) in _memory.playlists)
        if (names[id] case final BaseItemDto playlist) MediaTitle.of(playlist, playedAt: playedAt),
    ]..sort(_lastFirst);
    final recents = MediaRecents(
      hasSongs: any.isNotEmpty,
      hasFavorites: liked.isNotEmpty,
      song: songs.isEmpty ? null : MediaTitle.of(songs.first),
      books: await begun,
      lists: [...lists.take(mediaRecentLimit)],
    );
    await _memory.keepRecents(recents);
    return recents;
  }

  /// The albums that songs were heard from. A song from here and there tells nothing, unless there is nothing else.
  static List<MediaTitle> _findAlbums(List<BaseItemDto> songs) {
    final heard = <String, List<BaseItemDto>>{};
    for (final song in songs) {
      if (song.albumId case final String album) {
        (heard[album] ??= []).add(song);
      }
    }
    final whole = heard.values.where((songs) => songs.length >= mediaAlbumShare);
    return [for (final songs in whole.isEmpty ? heard.values : whole) MediaTitle.albumOf(songs.first)];
  }

  static int _lastFirst(MediaTitle a, MediaTitle b) {
    final longAgo = DateTime.utc(0);
    return (b.playedAt ?? longAgo).compareTo(a.playedAt ?? longAgo);
  }

  List<MediaEntry> _listRecents(MediaRecents recents) {
    final last = _memory.last.value;
    final song = last == null || !last.isSong ? recents.song : last.title;
    return [
      if (recents.hasSongs) _action('play/everything', MediaWord.everything, heading: MediaWord.shuffle),
      if (recents.hasFavorites) _action('play/favorites', MediaWord.favorites, heading: MediaWord.shuffle),
      if (song != null) _action('play/mix/${song.id}', MediaWord.mix, title: song, heading: MediaWord.shuffle),
      if (last != null) _action(goOn, MediaWord.goOn, title: last.title, heading: MediaWord.recent),
      for (final title in [
        ...recents.books.where((book) => last == null || !last.isBook || book.name != last.title.name),
        ...recents.lists,
      ])
        _entry(title, heading: MediaWord.recent, isPlayed: true),
    ];
  }

  List<MediaEntry> _openLibrary() {
    final device = [if (_onDevice != null) _place('onDevice', MediaWord.onDevice)];
    return [
      if (_isServerAway) ...device,
      _place('playlists', MediaWord.playlists),
      _place('albums', MediaWord.albums),
      _place('artists', MediaWord.artists),
      _place('genres', MediaWord.genres),
      _place('favorites', MediaWord.favorites),
      if (!_isServerAway) ...device,
    ];
  }

  /// What someone would go on with comes first, and below it the places for all else, as far as the server has them.
  Future<List<MediaEntry>> _openWatch() async {
    final places = await _shelves.getPlaces();
    final hasFiles = places.hasFilms || places.hasSeries || places.hasVideos;
    final [begun, nextUp, channels] = await Future.wait([
      hasFiles ? _videos.getBegun() : Future.value(const []),
      places.hasSeries ? _videos.getNextUp() : Future.value(const []),
      _shelves.findFavoriteChannels().then((channels) => [for (final channel in channels) MediaTitle.of(channel)]),
    ]);
    return [
      for (final title in begun) _entry(title, heading: MediaWord.leftHalfway),
      for (final title in nextUp) _entry(title, heading: MediaWord.nextUp),
      for (final title in channels) _entry(title, heading: MediaWord.favoriteChannels),
      if (places.hasFilms) _place('films', MediaWord.films, heading: MediaWord.watch),
      if (places.hasSeries) _place('series', MediaWord.series, heading: MediaWord.watch),
      if (places.hasVideos) _place('videos', MediaWord.videos, heading: MediaWord.watch),
      if (places.hasLiveTv) ...[
        _place('channels', MediaWord.channels, heading: MediaWord.watch),
        _place('recordings', MediaWord.recordings, heading: MediaWord.watch),
      ],
    ];
  }

  Future<List<MediaEntry>> _openRecordings() async {
    final (:running, :finished) = await _videos.getRecordings();
    return [
      for (final title in running) _entry(title, heading: MediaWord.recordingNow),
      for (final title in finished) _entry(title, heading: running.isEmpty ? null : MediaWord.recordings),
    ];
  }

  /// The episode to go on with, and then all of them by season. Of too many, those around that one.
  Future<List<MediaEntry>> _openSeries(String id) async {
    final (:next, :episodes) = await _videos.openSeries(id, limit: mediaListLimit - 1);
    return [
      if (next != null)
        MediaEntry(
          // Not that of the episode, which is in the list as well.
          id: 'play/series/$id',
          title: _say(MediaWord.goOn),
          detail: MediaTitle.describeEpisode(next),
          word: MediaWord.goOn,
          progress: next.progress,
        ),
      for (final episode in episodes)
        MediaEntry(
          id: 'play/episode/${episode.id}',
          title: episode.name ?? '',
          detail: episode.episodeCode ?? '',
          picture: episode.poster,
          heading: episode.seasonName,
          progress: episode.isPlayed ? 1 : episode.progress,
        ),
    ];
  }

  /// A long list by letter. What is most likely wanted stands above it under a heading of its own.
  Future<List<MediaEntry>> _openShelf(
    MediaShelf shelf, {
    List<MediaTitle> first = const [],
    (MediaWord first, MediaWord rest)? words,
  }) async {
    final all = await _shelves.get(shelf);
    final known = {for (final title in all) title.id: title};
    // Remembered ones may be gone by now, or have another name.
    final above = [for (final title in first) ?known[title.id]];
    final rest = {...known}..removeWhere((id, _) => above.any((title) => title.id == id));
    return [
      for (final title in above) _list(shelf, title, heading: words?.$1),
      if (all.length <= mediaListLimit)
        for (final title in rest.values) _list(shelf, title, heading: above.isEmpty ? null : words?.$2)
      else
        ..._listGroups(shelf, await _shelves.getGroups(shelf), heading: above.isEmpty ? null : words?.$2),
    ];
  }

  /// Of the favourites, a song takes the others along.
  MediaEntry _list(MediaShelf shelf, MediaTitle title, {MediaWord? heading, bool isPlayed = false}) =>
      shelf == MediaShelf.favoriteSongs
      ? _show(title, id: 'play/${shelf.name}/${title.id}', heading: heading)
      : _entry(title, heading: heading, isPlayed: isPlayed);

  List<MediaEntry> _listGroups(MediaShelf shelf, List<NameGroup<MediaTitle>> groups, {MediaWord? heading}) => [
    for (final group in groups)
      MediaEntry(
        id: '${shelf.name}/${Uri.encodeComponent(group.first)}/${group.part ?? 1}',
        title: group.label,
        heading: _sayOrNull(heading),
        opens: true,
      ),
  ];

  /// The last level, so all in it plays. Only books begin a level higher.
  Future<List<MediaEntry>> _openGroup(MediaShelf shelf, String first, int part) async {
    final groups = await _shelves.getGroups(shelf);
    final isAtEnd = shelf != MediaShelf.books;
    return groups.isEmpty
        ? const []
        : [for (final title in findGroup(groups, first, part: part).items) _list(shelf, title, isPlayed: isAtEnd)];
  }

  Future<List<MediaEntry>> _openFavorites() async {
    const headings = {
      MediaShelf.favoriteAlbums: MediaWord.albums,
      MediaShelf.favoriteArtists: MediaWord.artists,
      MediaShelf.favoritePlaylists: MediaWord.playlists,
      MediaShelf.favoriteSongs: MediaWord.songs,
    };
    final all = await Future.wait(headings.keys.map(_shelves.get));
    return [
      if (all.last.isNotEmpty) _action('play/favorites', MediaWord.shuffle),
      for (final (index, MapEntry(key: shelf, value: heading)) in headings.entries.indexed)
        if (all[index].length <= mediaFavoriteLimit)
          for (final title in all[index]) _list(shelf, title, heading: heading)
        else
          ..._listGroups(shelf, await _shelves.getGroups(shelf), heading: heading),
    ];
  }

  /// The albums of an artist or a genre, the newest first. Those who only sing along on others have songs.
  Future<List<MediaEntry>> _openHeap(BaseItemKind kind, String id) async {
    final isGenre = kind == BaseItemKind.musicGenre;
    final albums = (await _client.library.getItems(
      recursive: true,
      includeItemTypes: const [BaseItemKind.musicAlbum],
      albumArtistIds: isGenre ? null : [id],
      genreIds: isGenre ? [id] : null,
      sortBy: [
        // Of a genre there may be more than fit.
        if (isGenre) ItemSortBy.dateCreated else ...const [ItemSortBy.premiereDate, ItemSortBy.productionYear],
        ItemSortBy.sortName,
      ],
      sortOrder: const [SortOrder.descending],
      enableImageTypes: const [ImageType.primary],
      imageTypeLimit: 1,
      enableUserData: false,
      enableTotalRecordCount: false,
      limit: mediaListLimit - 1,
    )).items;
    final entries = albums.isEmpty
        ? _listSongs(kind, id, await _music.getSongs(BaseItemDto.of(id: id, type: kind)))
        : [for (final album in albums) _entry(MediaTitle.of(album))];
    return [if (entries.isNotEmpty) _action('shuffle/${_names[kind]}/$id', MediaWord.shuffle), ...entries];
  }

  Future<List<MediaEntry>> _openPlaylist(String id) async {
    final songs = await _getEntries(id);
    return [
      if (songs.isNotEmpty) ...[
        _action('shuffle/playlist/$id', MediaWord.shuffle),
        _action('play/playlist/$id', MediaWord.inOrder),
        ..._listSongs(BaseItemKind.playlist, id, songs).take(mediaListLimit - 2),
      ],
    ];
  }

  /// Each takes the list along. A song can be in a playlist twice, so its place counts too.
  List<MediaEntry> _listSongs(BaseItemKind kind, String id, List<BaseItemDto> songs) => [
    for (final (index, song) in songs.indexed)
      MediaEntry(
        id: 'play/${_names[kind]}/$id/$index/${song.id}',
        title: song.name ?? '',
        detail: song.artistLine,
        picture: MediaTitle.of(song).picture,
      ),
  ];

  Future<List<MediaEntry>> _openBook(String id) async {
    final book = await _findBook(id);
    if (book == null) {
      return const [];
    }

    final Audiobook(:files, :current, :isBegun) = book;
    final name = files.length > 1 ? files[current].name : null;
    final bookId = files.first.id!;
    return [
      if (isBegun)
        MediaEntry(
          id: 'play/book/$bookId',
          title: _say(MediaWord.goOn),
          detail: name ?? '',
          word: MediaWord.goOn,
          progress: book.progress,
        ),
      _action('play/book/$bookId/${files.first.id}/0', MediaWord.fromStart),
      ...await _listParts(book),
    ];
  }

  /// The files of a book, or the chapters in the only one. Of too many, those around the place someone is at.
  Future<List<MediaEntry>> _listParts(Audiobook book) async {
    const limit = mediaListLimit - 2;
    final Audiobook(:files, :current, :first) = book;
    if (files.length > 1) {
      return [
        for (final file in takeAround(files, current, limit: limit).$1)
          MediaEntry(
            id: 'play/book/${first.id}/${file.id}',
            title: file.name ?? '',
            progress: Audiobook([file]).progress,
          ),
      ];
    }

    final item = await _library.getItem(first.id!);
    final place = (item.userData?.playbackPositionTicks ?? 0).ticks;
    final chapters = mapChapters(item);
    final latest = chapters.lastIndexWhere((chapter) => chapter.start <= place);
    return [
      if (chapters.length > 1)
        for (final chapter in takeAround(chapters, latest, limit: limit).$1)
          MediaEntry(
            id: 'play/book/${first.id}/${first.id}/${chapter.start.inMilliseconds}',
            title: chapter.name,
            picture: chapter.picture,
          ),
    ];
  }

  Future<List<MediaEntry>> _openDevice() async {
    final titles = [...?await _onDevice?.getTitles()];
    return [
      if (titles.any((title) => title.type != BaseItemKind.audioBook)) _action('shuffle/onDevice', MediaWord.shuffle),
      for (final title in titles) _show(MediaTitle.of(title), id: 'play/onDevice/${title.id}'),
    ];
  }

  Future<MediaPlay> _play(String id) async {
    final path = id.split('/');
    final play = await _lineUp(path);
    if (play.items.isEmpty) {
      throw const MediaException(MediaProblem.nothingHere);
    }

    if (path case [_, 'playlist', final id, ...]) {
      unawaited(_notePlaylist(id));
    }
    return play;
  }

  Future<MediaPlay> _lineUp(List<String> path) async => switch (path) {
    ['play', 'goOn'] => await _goOn(),
    ['play', 'everything'] => await _shuffle(const MusicQuery(MusicKind.songs)),
    ['play', 'favorites'] => await _shuffle(
      MusicQuery(MusicKind.songs, choices: const FilterChoices().toggle(FilterGroup.liked, FilterChoice.liked.name)),
    ),
    // The song itself comes first in its own mix.
    ['play', 'mix', final id] => MediaPlay(await _music.getMix(BaseItemDto.of(id: id))),
    ['play', 'favoriteSongs', final id] => await _playFavorite(id),
    ['play', 'onDevice', final id] => _resume(await _onDevice?.getSongs(id) ?? const []),
    ['shuffle', 'onDevice'] => await _shuffleDevice(),
    ['play', 'book', final id] => _resume((await _findBook(id))?.files ?? const []),
    ['play', 'book', final id, final fileId] => await _playPart(id, fileId),
    ['play', 'book', final id, final fileId, final place] => await _playPart(
      id,
      fileId,
      from: Duration(milliseconds: int.tryParse(place) ?? 0),
    ),
    ['play', 'playlist', final id] => MediaPlay(await _getEntries(id)),
    ['play', 'playlist', final id, final index, final songId] => _playFrom(await _getEntries(id), index, songId),
    ['shuffle', 'playlist', final id] => MediaPlay(await _getEntries(id, isShuffled: true), isShuffled: true),
    ['play', 'film' || 'channel' || 'recording', final id] => await _videos.playOne(id),
    ['play', 'episode', final id] => await _videos.playEpisode(id),
    ['play', 'series', final id] => await _videos.playSeries(id),
    ['play', final name, final id] when _findKind(name) != null => MediaPlay(
      await _music.getSongs(BaseItemDto.of(id: id, type: _findKind(name))),
    ),
    ['play', final name, final id, final index, final songId] when _findKind(name) != null => _playFrom(
      await _music.getSongs(BaseItemDto.of(id: id, type: _findKind(name))),
      index,
      songId,
    ),
    ['shuffle', final name, final id] when _findKind(name) != null => MediaPlay(
      await _music.getSongsToMix(BaseItemDto.of(id: id, type: _findKind(name))),
      isShuffled: true,
    ),
    _ => const MediaPlay([]),
  };

  /// Only of what has songs.
  static BaseItemKind? _findKind(String name) => switch (name) {
    'album' || 'artist' || 'genre' || 'playlist' => _names.entries.firstWhere((kind) => kind.value == name).key,
    _ => null,
  };

  Future<MediaPlay> _shuffle(MusicQuery query) async => MediaPlay(await _music.pick(query), isShuffled: true);

  /// Somebody may have changed the list since it was shown. One that is gone from it plays nothing.
  static MediaPlay _playFrom(List<BaseItemDto> songs, String index, String songId) {
    final place = int.tryParse(index) ?? 0;
    final start = songs.elementAtOrNull(place)?.id == songId ? place : songs.indexWhere((song) => song.id == songId);
    return start < 0 ? const MediaPlay([]) : MediaPlay(songs, start: start);
  }

  /// It is one of the first from now on.
  Future<void> _notePlaylist(String id) async {
    try {
      if ((await _library.getItems([id])).firstOrNull case final BaseItemDto playlist) {
        await _memory.notePlaylist(playlist);
      }
    } on Exception catch (error, stack) {
      _logger.error('Could not note a playlist', error, stack);
    }
  }

  /// What can be heard in a playlist. Of the videos in one it is the sound.
  Future<List<BaseItemDto>> _getEntries(String id, {bool isShuffled = false}) async {
    final playlist = BaseItemDto.of(id: id, type: BaseItemKind.playlist);
    final songs = await (isShuffled ? _music.getSongsToMix(playlist) : _music.getSongs(playlist));
    return [
      for (final song in songs)
        if (song.isHeard || shownKinds.contains(song.type)) song.asSound,
    ];
  }

  Future<MediaPlay> _playFavorite(String id) async {
    final titles = await _shelves.get(MediaShelf.favoriteSongs);
    final (around, _) = takeAround(titles, titles.indexWhere((title) => title.id == id));
    final songs = await _library.getItems([for (final title in around) title.id]);
    return _playFrom(songs, '0', id);
  }

  /// A book goes on where someone is in it, and all else begins.
  static MediaPlay _resume(List<BaseItemDto> items) {
    final isBook = items.firstOrNull?.type == BaseItemKind.audioBook;
    final (around, start) = takeAround(items, isBook ? Audiobook(items).current : 0);
    return MediaPlay(around, start: start);
  }

  Future<MediaPlay> _playPart(String id, String fileId, {Duration? from}) async {
    final files = (await _findBook(id))?.files ?? const [];
    final index = files.indexWhere((file) => file.id == fileId);
    if (index < 0) {
      return const MediaPlay([]);
    }

    final (around, start) = takeAround(files, index);
    return MediaPlay(around, start: start, from: from);
  }

  Future<MediaPlay> _shuffleDevice() async {
    final titles = await _onDevice?.getTitles() ?? const [];
    final songs = await Future.wait([for (final title in titles) _onDevice!.getSongs(title.id!)]);
    final mixed = [...songs.expand((songs) => songs).where((song) => song.isSong)]..shuffle();
    return MediaPlay([...mixed.take(queueLimit)], isShuffled: true);
  }

  /// The queue of last time. Where this device knows of none, what was heard last elsewhere, and else anything.
  Future<MediaPlay> _goOn() async {
    if (_memory.last.value case final LastQueue last) {
      final play = last.isBook ? _resume((await _findBook(last.title.id))?.files ?? const []) : await _bringBack(last);
      if (play.items.isNotEmpty) {
        return play;
      }
    }

    final MediaRecents(:books, :lists) = _memory.recents ?? await _getRecents();
    final latest = ([...books, ...lists]..sort(_lastFirst)).firstOrNull;
    return _lineUp((latest == null ? 'play/everything' : _entry(latest, isPlayed: true).id).split('/'));
  }

  Future<MediaPlay> _bringBack(LastQueue last) async {
    final Halfway(:itemIds, :index, :partId, :position) = last.left;
    final [listed, files] = await Future.wait([
      _library.getItems(itemIds),
      if (partId == null) Future.value(const <BaseItemDto>[]) else _extras.getParts(itemIds[index]),
    ]);
    // Whoever is not in front of a page listens, also to a video that comes after a song.
    final items = [for (final item in listed) item.asSound];
    final found = {for (final item in items) item.id};
    if (!found.contains(itemIds[index])) {
      return const MediaPlay([]);
    }

    // The same song may be in there more than once.
    final start = itemIds.take(index).where(found.contains).length;
    if (last.isSong) {
      return MediaPlay(items, start: start, from: position);
    }

    // The other files of a film stand right after it, as they are played.
    final parts = [for (final file in files) file.asSound];
    final all = [
      for (final (place, item) in items.indexed) ...[
        (item: item, place: place, part: null),
        if (place == start)
          for (final (part, file) in parts.indexed) (item: file, place: place, part: part),
      ],
    ];
    final left = all.indexWhere((file) => file.place == start && file.item.id == (partId ?? itemIds[index]));
    if (left < 0) {
      return MediaPlay(items, start: start, from: items[start].resumePosition);
    }

    final next = _findNext([for (final file in all) file.item], left, isBegun: position > Duration.zero);
    final (:item, :place, :part) = all[next];
    // Of a place close to the beginning the server says nothing.
    final isSame = next == left && item.resumePosition == Duration.zero && !_isOver(item);
    return MediaPlay(
      items,
      start: place,
      parts: part == null ? null : (files: parts, start: part),
      from: isSame ? position : item.resumePosition,
    );
  }

  /// Where to go on in [items], of which the one at [left] was on last here. Someone may have finished that elsewhere, and
  /// some of those after it. Once there is nothing left, all of them begin anew.
  static int _findNext(List<BaseItemDto> items, int left, {required bool isBegun}) {
    final last = isBegun ? left : left - 1;
    if (last < 0 || (isBegun && !_isOver(items[last]))) {
      return left;
    }

    final heardAt = items[last].userData?.lastPlayedDate;
    bool isSince(DateTime? other) => heardAt != null && other != null && other.isAfter(heardAt);
    // What they knew before that comes once more.
    return max(0, items.indexWhere((item) => !_isOver(item) || !isSince(item.userData?.lastPlayedDate), last + 1));
  }

  /// Whether someone saw or heard this video to its end. While they are in it, the server has it as not played.
  static bool _isOver(BaseItemDto item) =>
      !item.isSong &&
      item.isPlayed &&
      item.resumePosition == Duration.zero &&
      (item.runtime ?? Duration.zero) >= minimumResumeRuntime;

  /// The one with this file. The server knows best where someone is in it. One that is on this device does not wait long
  /// for that.
  Future<Audiobook?> _findBook(String id) async {
    bool isIt(Audiobook book) => book.files.any((file) => file.id == id);
    final own = (await _getOwnBooks()).where(isIt).firstOrNull;
    final asked = _shelves.getBooks();
    try {
      final books = await (own == null ? asked : asked.timeout(hereWait));
      return books.where(isIt).firstOrNull ?? own;
    } on Exception catch (error) {
      if (own == null || (error is! ServerUnreachable && error is! TimeoutException)) {
        rethrow;
      }

      return own;
    }
  }

  Future<List<Audiobook>> _getOwnBooks() async {
    final titles = await _onDevice?.getTitles() ?? const [];
    final books = titles.where((title) => title.type == BaseItemKind.audioBook);
    return [...(await Future.wait(books.map((book) => _onDevice!.getSongs(book.id!)))).map(Audiobook.new)];
  }

  Future<List<MediaTitle>> _getBegun() async => [
    ...([
      ...(await _shelves.get(MediaShelf.books)).where((book) => book.progress! > 0 && book.progress! < 1),
    ]..sort(_lastFirst)).take(mediaBegunLimit),
  ];

  Future<List<BaseItemDto>> _getSongs({required int limit, ItemFilter? filter, ItemSortBy? sort}) async =>
      (await _client.library.getItems(
        recursive: true,
        includeItemTypes: const [BaseItemKind.audio],
        filters: filter == null ? null : [filter],
        sortBy: sort == null ? null : [sort],
        sortOrder: sort == null ? null : const [SortOrder.descending],
        enableImageTypes: const [ImageType.primary],
        imageTypeLimit: 1,
        enableTotalRecordCount: false,
        limit: limit,
      )).items;

  /// A place of ours.
  MediaEntry _place(String id, MediaWord word, {MediaWord? heading}) =>
      MediaEntry(id: id, title: _say(word), word: word, heading: _sayOrNull(heading), opens: true);

  /// Something of ours to play, which may be about [title].
  MediaEntry _action(String id, MediaWord word, {MediaTitle? title, MediaWord? heading}) => MediaEntry(
    id: id,
    title: _say(word),
    detail: title == null ? '' : [title.name, title.detail].where((part) => part.isNotEmpty).join(' · '),
    word: word,
    picture: title?.picture,
    heading: _sayOrNull(heading),
  );

  /// An album, a song and so on. What holds others opens, unless it [isPlayed] at once.
  MediaEntry _entry(MediaTitle title, {MediaWord? heading, bool isPlayed = false}) {
    final MediaTitle(:type, :id) = title;
    final name = _names[type];
    if (name == null) {
      return _show(title, id: 'play/mix/$id', heading: heading);
    }

    if (!isPlayed && !_whole.contains(type)) {
      return _show(title, id: '$name/$id', heading: heading, opens: true);
    }

    final hasOrder = type != BaseItemKind.musicArtist && type != BaseItemKind.musicGenre;
    return _show(title, id: '${hasOrder ? 'play' : 'shuffle'}/$name/$id', heading: heading);
  }

  MediaEntry _show(MediaTitle title, {required String id, MediaWord? heading, bool opens = false}) => MediaEntry(
    id: id,
    title: title.name,
    detail: title.detail,
    picture: title.picture,
    heading: _sayOrNull(heading),
    opens: opens,
    // Songs of an album look alike, and a genre has no picture.
    isTile: title.type != BaseItemKind.audio && title.type != BaseItemKind.musicGenre,
    progress: title.progress,
  );

  String? _sayOrNull(MediaWord? word) => word == null ? null : _say(word);

  void _onHeard(LastQueue? queue) {
    final before = _heard;
    if (queue?.title.id == before?.title.id) {
      return;
    }

    _heard = queue;
    // Someone is at another place in it now. Between songs there is no need to ask for all books again.
    if ([before, queue].any((queue) => queue?.isBook ?? false)) {
      _shelves.dropBooks();
    }
    _changes.add('home');
    if ([before, queue].any((queue) => queue?.title.isVideo ?? false)) {
      _changes.add('watch');
    }
  }

  Future<T> _answer<T>(Future<T> Function() ask, {bool isFromServer = true}) async {
    try {
      final answer = await ask().timeout(mediaAnswerLimit);
      if (isFromServer) {
        _noteServer(isAway: false);
      }
      return answer;
    } on Exception catch (error, stack) {
      final problem = switch (error) {
        MediaException(:final problem) => problem,
        ServerUnreachable() || TimeoutException() => MediaProblem.serverAway,
        RequestRejected(isUnauthorized: true) => MediaProblem.signedOut,
        RequestRejected(statusCode: 404) => MediaProblem.nothingHere,
        _ => MediaProblem.failed,
      };
      if (problem == MediaProblem.failed) {
        _logger.error('No answer for a list', error, stack);
      }
      if (isFromServer) {
        _noteServer(isAway: problem == MediaProblem.serverAway);
      }
      throw MediaException(problem);
    }
  }

  void _noteServer({required bool isAway}) {
    if (isAway != _isServerAway) {
      _isServerAway = isAway;
      _changes.add('library');
    }
  }
}
