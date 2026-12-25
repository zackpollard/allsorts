import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/audiobooks.dart';
import '../books/reading_facts.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import '../library/plain_names.dart';
import 'media_shelves.dart';

/// What someone asked for with their voice, as far as whoever listened made sense of it.
class MediaWish {
  const MediaWish({this.words = '', this.song, this.album, this.artist, this.playlist, this.genre});

  /// All of it, as it was said.
  final String words;
  final String? song;
  final String? album;
  final String? artist;
  final String? playlist;
  final String? genre;

  /// "Play", and nothing more.
  bool get isEmpty => [words, song, album, artist, playlist, genre].every((part) => (part ?? '').trim().isEmpty);
}

/// How well a name fits what was said, the best first.
enum _Fit { same, begins, contains }

/// Finds music, audiobooks, films, series and channels by what people say.
class MediaSearch {
  MediaSearch({required JellyfinClient client, required MediaShelves shelves}) : _client = client, _shelves = shelves;

  /// In the order they count in. Where a song and an album fit equally well, it is the song.
  static const kinds = [
    BaseItemKind.audio,
    BaseItemKind.musicAlbum,
    BaseItemKind.musicArtist,
    BaseItemKind.playlist,
    BaseItemKind.audioBook,
    BaseItemKind.movie,
    BaseItemKind.series,
    BaseItemKind.tvChannel,
  ];

  /// Between a title and whose it is.
  static final _by = RegExp(r'\s+by\s+', caseSensitive: false);

  static final _contracted = RegExp(r'(?<=..)(s|t|d|m|re|ll|ve)$');

  final JellyfinClient _client;
  final MediaShelves _shelves;

  /// All that goes by a name, for each of [kinds]. A book is there with its first file.
  Future<List<List<BaseItemDto>>> find(String words) => _find(words, kinds);

  /// The one thing that was meant, or null when nothing goes by that name. Never something else instead.
  Future<BaseItemDto?> findBest(MediaWish wish) async {
    final MediaWish(:words, :song, :album, :artist, :playlist, :genre) = wish;
    final attempts = [
      if (_isSaid(playlist)) () => _findNamed(playlist!, const [BaseItemKind.playlist]),
      if (_isSaid(song)) () => _findNamed(song!, const [BaseItemKind.audio], artist: artist),
      if (_isSaid(album)) () => _findNamed(album!, const [BaseItemKind.musicAlbum], artist: artist),
      if (_isSaid(artist) && !_isSaid(song) && !_isSaid(album))
        () => _findNamed(artist!, const [BaseItemKind.musicArtist]),
      if (_isSaid(genre)) () => _findGenre(genre!),
      if (_isSaid(words)) () => _findSaid(words),
    ];
    for (final attempt in attempts) {
      if (await attempt() case final BaseItemDto found) {
        return found;
      }
    }
    return null;
  }

  static bool _isSaid(String? part) => part != null && part.trim().isNotEmpty;

  /// The channels come last among what is called the same. So nobody waits for their long list where that is found already.
  Future<BaseItemDto?> _findWhole(String words) async {
    final found = await _findNamed(words, [...kinds.where((kind) => kind != BaseItemKind.tvChannel)]);
    if (found != null && _fit(found, words) == _Fit.same) {
      return found;
    }

    final channel = await _findNamed(words, const [BaseItemKind.tvChannel]);
    final isCloser = channel != null && (found == null || _fit(channel, words).index < _fit(found, words).index);
    return isCloser ? channel : found;
  }

  /// "Stand by Me" is a name, and "Stand by Me by Ben E. King" has one at its end.
  Future<BaseItemDto?> _findSaid(String words) async {
    final whole = _findWhole(words);
    final split = _by.allMatches(words).lastOrNull;
    if (split == null) {
      return whole;
    }

    final work = _findNamed(words.substring(0, split.start), const [
      BaseItemKind.audio,
      BaseItemKind.musicAlbum,
      BaseItemKind.audioBook,
    ], artist: words.substring(split.end));
    final [asName, asWork] = await Future.wait([whole, work]);
    return asName != null && _fit(asName, words) == _Fit.same ? asName : asWork ?? asName;
  }

  Future<BaseItemDto?> _findNamed(String name, List<BaseItemKind> kinds, {String? artist}) async {
    List<String>? artistIds;
    if (_isSaid(artist)) {
      final artists = await _findRanked(artist!, const [BaseItemKind.musicArtist]);
      artistIds = [for (final artist in artists.take(mediaArtistLimit)) artist.id!];
      if (artistIds.isEmpty) {
        return null;
      }
    }

    return (await _findRanked(name, kinds, artistIds: artistIds)).firstOrNull;
  }

  /// Only by its whole name, because every other word is in the name of some song.
  Future<BaseItemDto?> _findGenre(String name) async {
    final genres = await _shelves.get(MediaShelf.genres);
    return [
      for (final genre in genres) BaseItemDto.of(id: genre.id, name: genre.name, type: genre.type),
    ].where((genre) => _isCalled(genre, name)).firstOrNull;
  }

  /// The best first.
  Future<List<BaseItemDto>> _findRanked(String name, List<BaseItemKind> kinds, {List<String>? artistIds}) async {
    final found = await _find(name, kinds, artistIds: artistIds);
    final ranked = [
      for (final (kind, items) in found.indexed)
        for (final (place, item) in items.indexed)
          (
            item: item,
            rank: [_fit(item, name).index, kind, item.isFavorite ? 0 : 1, -(item.userData?.playCount ?? 0), place],
          ),
    ]..sort((a, b) => _compare(a.rank, b.rank));
    return [for (final (:item, rank: _) in ranked) item];
  }

  static int _compare(List<int> a, List<int> b) => [
    for (final (index, value) in a.indexed) value.compareTo(b[index]),
  ].firstWhere((order) => order != 0, orElse: () => 0);

  static _Fit _fit(BaseItemDto item, String said) {
    final wanted = spokenName(said);
    if (_isCalled(item, said)) {
      return _Fit.same;
    }

    return _namesOf(item).any((name) => name.startsWith('$wanted ')) ? _Fit.begins : _Fit.contains;
  }

  static bool _isCalled(BaseItemDto item, String said) =>
      _namesOf(item).any((name) => _join(name) == _join(spokenName(said)));

  static bool _holds(BaseItemDto item, String said) =>
      _isCalled(item, said) || _namesOf(item).any((name) => name.contains(spokenName(said)));

  /// The files of a book are called something else than the book.
  static List<String> _namesOf(BaseItemDto item) => [
    for (final name in [?item.name, ?item.wholeName]) spokenName(name),
  ];

  /// "AC DC" is AC/DC, and "Hip Hop" is Hiphop.
  static String _join(String words) => words.replaceAll(' ', '');

  /// The server finds a name by the signs in it, which nobody says: "Simon & Garfunkel" has no "and" for it, and "Don't"
  /// is two words. So when nothing is called [name], all that has its longest word is looked through as well.
  Future<List<List<BaseItemDto>>> _find(String name, List<BaseItemKind> kinds, {List<String>? artistIds}) async {
    final said = name.trim();
    final found = await _askAll(said, kinds, artistIds: artistIds);
    final word = _longestWord(said);
    final isFound = found.any((items) => items.any((item) => _isCalled(item, said)));
    if (isFound || word.isEmpty || word == said.toLowerCase()) {
      return found;
    }

    final others = await _askAll(word, kinds, artistIds: artistIds);
    return [
      for (final (index, items) in found.indexed)
        [
          ...{
            for (final item in items.followedBy(others[index].where((item) => _holds(item, said)))) item.id: item,
          }.values,
        ],
    ];
  }

  /// Without what may stand behind an apostrophe. Every name that has the whole word also has what is left.
  static String _longestWord(String said) => spokenName(said)
      .split(' ')
      .where((word) => word != 'and')
      .map((word) => word.replaceFirst(_contracted, ''))
      .fold('', (longest, word) => word.length > longest.length ? word : longest);

  Future<List<List<BaseItemDto>>> _askAll(String name, List<BaseItemKind> kinds, {List<String>? artistIds}) =>
      Future.wait([
        for (final kind in kinds)
          switch (kind) {
            BaseItemKind.audioBook => _findBooks(name, artistIds: artistIds),
            BaseItemKind.musicArtist => _shelves.findArtists(name),
            BaseItemKind.tvChannel => _findChannels(name),
            _ => _ask(name, kind, artistIds: artistIds),
          },
      ]);

  /// The server looks for a name anywhere in another one, and does not mind accents and capitals.
  Future<List<BaseItemDto>> _ask(String name, BaseItemKind kind, {List<String>? artistIds}) async =>
      (await _client.library.getItems(
        searchTerm: name,
        recursive: true,
        includeItemTypes: [kind],
        artistIds: artistIds,
        mediaTypes: kind == BaseItemKind.playlist ? const [MediaType.audio] : null,
        enableImageTypes: const [ImageType.primary],
        imageTypeLimit: 1,
        enableTotalRecordCount: false,
        limit: mediaSearchLimit,
      )).items;

  /// It does not know the names of books that come in several files.
  Future<List<BaseItemDto>> _findBooks(String name, {List<String>? artistIds}) async {
    final wanted = spokenName(name);
    return [
      for (final book in await _shelves.getBooks())
        if (spokenName(book.name).contains(wanted) && (artistIds == null || _isBy(book, artistIds))) book.first,
    ].take(mediaSearchLimit).toList();
  }

  /// The server lists no channels among all else.
  Future<List<BaseItemDto>> _findChannels(String name) async {
    final wanted = spokenName(name);
    return [
      for (final channel in await _shelves.findChannels())
        if (spokenName(channel.name ?? '').contains(wanted)) channel,
    ].take(mediaSearchLimit).toList();
  }

  static bool _isBy(Audiobook book, List<String> artistIds) =>
      [...book.first.albumArtists, ...book.first.artistItems].any((artist) => artistIds.contains(artist.id));
}
