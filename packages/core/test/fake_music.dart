import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fakes.dart';

/// Answers questions about music and audiobooks the way the server does, out of [items].
class FakeMusic extends FakeServer {
  FakeMusic(Iterable<Map<String, Object?>> items) : items = [...items] {
    answers.addAll({
      'GET /Items': (request) => _answer(
        entries[request.uri.queryParameters['parentId']] ?? this.items,
        // What is in a playlist does not know about it.
        {...request.uri.queryParametersAll}
          ..removeWhere((key, value) => key == 'parentId' && entries.containsKey(value.single)),
      ),
      for (final path in ['/Artists', '/Artists/AlbumArtists'])
        'GET $path': (request) => _answer(_artists, request.uri.queryParametersAll),
      'GET /Genres': (request) => _answer(_genres, request.uri.queryParametersAll),
      'GET /UserViews': {
        'Items': [
          {'Id': 'music', 'Name': 'Music', 'Type': 'CollectionFolder', 'CollectionType': 'music'},
        ],
      },
    });
  }

  final List<Map<String, Object?>> items;

  /// What is in each playlist, by its ID.
  final entries = <String, List<Map<String, Object?>>>{};

  Iterable<Map<String, Object?>> get _artists => items.where((item) => item['Type'] == 'MusicArtist');

  Iterable<Map<String, Object?>> get _genres => items.where((item) => item['Type'] == 'MusicGenre');

  @override
  Future<ApiResponse> send(ApiRequest request) {
    final path = request.uri.path;
    final found = switch (request.uri.pathSegments) {
      ['Items', final id] => items.where((item) => item['Id'] == id).firstOrNull,
      ['Items', final id, 'InstantMix'] => switch (items.where((item) => item['Id'] == id).firstOrNull) {
        final song? => {
          'Items': [song, ...items.where((item) => item['Type'] == 'Audio' && item != song).take(9)],
        },
        null => null,
      },
      _ => null,
    };
    if (found != null) {
      answers.putIfAbsent('GET $path', () => found);
    }
    return super.send(request);
  }

  /// Adds a playlist with the songs in it.
  void addPlaylist(Map<String, Object?> playlist, List<Map<String, Object?>> songs) {
    final id = playlist['Id']! as String;
    items.add(playlist);
    entries[id] = songs;
    answers['GET /Playlists/${Uri.encodeComponent(id)}/Items'] = (request) =>
        _answer(entries[id]!, request.uri.queryParametersAll);
  }

  static Map<String, Object?> _answer(Iterable<Map<String, Object?>> items, Map<String, List<String>> query) {
    Set<String>? read(String name) => query[name]?.expand((value) => value.split(',')).toSet();
    final types = read('includeItemTypes');
    final filters = read('filters') ?? const {};
    final artists = {...?read('artistIds'), ...?read('albumArtistIds')};
    final genres = read('genreIds');
    final parent = query['parentId']?.single;
    final term = switch (query['searchTerm']?.single) {
      final String term => _clean(term).trim(),
      null => null,
    };
    final media = read('mediaTypes');
    final found = [
      for (final item in items)
        if (_fits(read('ids'), [item['Id']]) &&
            _fits(types, [item['Type']]) &&
            _fits(media, [item['MediaType']]) &&
            _fits(genres, item['GenreIds'] as List<Object?>? ?? const []) &&
            _fits(artists.isEmpty ? null : artists, _artistsOf(item)) &&
            (parent == null || parent == 'music' || item['ParentId'] == parent || item['AlbumId'] == parent) &&
            (!(filters.contains('IsFavorite') || query['isFavorite']?.single == 'true') ||
                _data(item)['IsFavorite'] == true) &&
            (!filters.contains('IsPlayed') || _data(item)['Played'] == true) &&
            (term == null || _clean(item['Name']! as String).contains(term)))
          item,
    ];
    if (query['sortBy']?.first == 'DatePlayed') {
      found.sort((a, b) => '${_data(b)['LastPlayedDate']}'.compareTo('${_data(a)['LastPlayedDate']}'));
    }
    final start = int.parse(query['startIndex']?.single ?? '0');
    final limit = int.parse(query['limit']?.single ?? '${found.length}');
    return {
      'Items': found.sublist(min(start, found.length), min(start + limit, found.length)),
      'TotalRecordCount': found.length,
    };
  }

  /// How names are compared since Jellyfin 12.
  static String _clean(String name) =>
      plainName(name).replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ').replaceAll(RegExp(r'\s+'), ' ');

  static bool _fits(Set<String>? wanted, List<Object?> values) => wanted == null || values.any(wanted.contains);

  static Map<String, Object?> _data(Map<String, Object?> item) => item['UserData'] as Map<String, Object?>? ?? const {};

  static List<Object?> _artistsOf(Map<String, Object?> item) => [
    for (final key in ['ArtistItems', 'AlbumArtists'])
      for (final artist in item[key] as List<Object?>? ?? const []) (artist! as Map<String, Object?>)['Id'],
  ];
}

Map<String, Object?> _by(String? artist) => artist == null
    ? const {}
    : {
        'Artists': [artist],
        'AlbumArtist': artist,
        for (final key in ['ArtistItems', 'AlbumArtists'])
          key: [
            {'Id': 'artist $artist', 'Name': artist},
          ],
      };

Map<String, Object?> _heard({bool isFavorite = false, int plays = 0, DateTime? at}) => {
  'UserData': {
    'IsFavorite': isFavorite,
    'Played': plays > 0,
    'PlayCount': plays,
    'LastPlayedDate': ?at?.toIso8601String(),
  },
};

/// IDs are made of the name where none is given.
Map<String, Object?> aSong(
  String name, {
  String? id,
  String? by,
  String? album,
  String? genre,
  bool isFavorite = false,
  int plays = 0,
  DateTime? at,
}) => {
  'Id': id ?? 'song $name',
  'Name': name,
  'Type': 'Audio',
  'MediaType': 'Audio',
  ..._by(by),
  if (album != null) ...{'Album': album, 'AlbumId': 'album $album', 'AlbumPrimaryImageTag': 'tag'},
  if (genre != null) 'GenreIds': ['genre $genre'],
  ..._heard(isFavorite: isFavorite, plays: plays, at: at),
};

Map<String, Object?> anAlbum(String name, {String? id, String? by, String? genre, bool isFavorite = false}) => {
  'Id': id ?? 'album $name',
  'Name': name,
  'SortName': plainName(name),
  'Type': 'MusicAlbum',
  'ImageTags': {'Primary': 'tag'},
  ..._by(by),
  if (genre != null) 'GenreIds': ['genre $genre'],
  ..._heard(isFavorite: isFavorite),
};

Map<String, Object?> anArtist(String name, {bool isFavorite = false}) => {
  'Id': 'artist $name',
  'Name': name,
  'SortName': plainName(name),
  'Type': 'MusicArtist',
  ..._heard(isFavorite: isFavorite),
};

Map<String, Object?> aGenre(String name) => {'Id': 'genre $name', 'Name': name, 'Type': 'MusicGenre'};

Map<String, Object?> aPlaylist(String name, {bool isFavorite = false}) => {
  'Id': 'list $name',
  'Name': name,
  'SortName': plainName(name),
  'Type': 'Playlist',
  'MediaType': 'Audio',
  ..._heard(isFavorite: isFavorite),
};
