import 'dart:math';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fake_line.dart';
import 'fakes.dart';

/// Answers questions about music, audiobooks and videos the way the server does, out of [items].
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
      'GET /UserViews': (request) => {
        'Items': [
          {'Id': 'music', 'Name': 'Music', 'Type': 'CollectionFolder', 'CollectionType': 'music'},
          if (channels.isNotEmpty) {'Id': 'tv', 'Name': 'TV', 'Type': 'UserView', 'CollectionType': 'livetv'},
        ],
      },
      'GET /Users/Me': {'Id': 'u1', 'Policy': <String, Object?>{}, 'Configuration': <String, Object?>{}},
      'GET /UserItems/Resume': (request) => {
        'Items': [
          for (final item in this.items)
            if (item['MediaType'] == request.uri.queryParameters['mediaTypes'] && _placeOf(item) > 0) item,
        ],
      },
      // It never sends anybody to a special.
      'GET /Shows/NextUp': (request) {
        final series = request.uri.queryParameters['seriesId'];
        final next = <Object?, Map<String, Object?>>{};
        for (final item in this.items) {
          final isLeft = item['Type'] == 'Episode' && item['ParentIndexNumber'] != 0 && _data(item)['Played'] != true;
          if (isLeft && (series == null ? _hasBegun(item['SeriesId']) : item['SeriesId'] == series)) {
            next.putIfAbsent(item['SeriesId'], () => item);
          }
        }
        return {
          'Items': [...next.values],
        };
      },
      'GET /LiveTv/Channels': (request) => {
        'Items': [
          for (final channel in channels)
            if (request.uri.queryParameters['isFavorite'] != 'true' || _data(channel)['IsFavorite'] == true) channel,
        ],
      },
      'GET /LiveTv/Recordings': (request) => {
        'Items': request.uri.queryParameters['isInProgress'] == 'true' ? recordingNow : recorded,
      },
      'GET /LiveTv/Timers': {'Items': <Object>[]},
    });
  }

  final List<Map<String, Object?>> items;

  /// What is in each playlist, by its ID.
  final entries = <String, List<Map<String, Object?>>>{};

  final channels = <Map<String, Object?>>[];
  final recordingNow = <Map<String, Object?>>[];
  final recorded = <Map<String, Object?>>[];

  bool _hasBegun(Object? seriesId) =>
      items.any((item) => item['SeriesId'] == seriesId && _data(item)['Played'] == true);

  static int _placeOf(Map<String, Object?> item) => _data(item)['PlaybackPositionTicks'] as int? ?? 0;

  Iterable<Map<String, Object?>> get _artists => items.where((item) => item['Type'] == 'MusicArtist');

  Iterable<Map<String, Object?>> get _genres => items.where((item) => item['Type'] == 'MusicGenre');

  @override
  Future<ApiResponse> send(ApiRequest request) {
    final path = request.uri.path;
    final Object? found = switch (request.uri.pathSegments) {
      ['Items', final id] => [
        ...items,
        ...channels,
        ...recordingNow,
        ...recorded,
      ].where((item) => item['Id'] == id).firstOrNull,
      ['Shows', final id, 'Episodes'] => (request) => _answerEpisodes(id, request.uri.queryParameters),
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

  /// Specials come first, as from the server.
  Map<String, Object?> _answerEpisodes(String seriesId, Map<String, String> query) {
    int? read(String name) => int.tryParse(query[name] ?? '');
    final episodes = [...items.where((item) => item['Type'] == 'Episode' && item['SeriesId'] == seriesId)]
      ..sort((a, b) => (a['ParentIndexNumber']! as int).compareTo(b['ParentIndexNumber']! as int));
    final season = read('season');
    final found = [...episodes.where((item) => season == null || item['ParentIndexNumber'] == season)];
    final start = max(0, found.indexWhere((item) => item['Id'] == query['startItemId']));
    return {
      'Items': [...found.skip(start).take(read('limit') ?? found.length)],
    };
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

/// [heard] is how many of its [minutes] someone has seen, the last time [at] then.
Map<String, Object?> _watched({int heard = 0, bool isPlayed = false, DateTime? at, int minutes = 60}) => {
  'RunTimeTicks': Duration(minutes: minutes).inTicks,
  'UserData': {
    'Played': isPlayed,
    'PlaybackPositionTicks': Duration(minutes: heard).inTicks,
    'PlayedPercentage': heard / minutes * 100,
    'LastPlayedDate': ?at?.toIso8601String(),
  },
};

/// A film, or another [type] of video that stands by itself.
Map<String, Object?> aFilm(
  String name, {
  String type = 'Movie',
  int? year,
  int heard = 0,
  bool isPlayed = false,
  DateTime? at,
  int minutes = 60,
}) => {
  'Id': 'film $name',
  'Name': name,
  'SortName': plainName(name),
  'Type': type,
  'MediaType': 'Video',
  'ProductionYear': year,
  'ImageTags': {'Primary': 'tag'},
  ..._watched(heard: heard, isPlayed: isPlayed, at: at, minutes: minutes),
};

Map<String, Object?> aSeries(String name) => {
  'Id': 'series $name',
  'Name': name,
  'SortName': plainName(name),
  'Type': 'Series',
};

Map<String, Object?> anEpisode(
  String series,
  int number, {
  int season = 1,
  int heard = 0,
  bool isPlayed = false,
  DateTime? at,
}) => {
  'Id': '$series $season $number',
  'Name': 'Part $number',
  'Type': 'Episode',
  'MediaType': 'Video',
  'SeriesId': 'series $series',
  'SeriesName': series,
  'SeasonName': season == 0 ? 'Specials' : 'Season $season',
  'ParentIndexNumber': season,
  'IndexNumber': number,
  ..._watched(heard: heard, isPlayed: isPlayed, at: at),
};

Map<String, Object?> aChannel(String number, String name, {bool isFavorite = false, String? isOn}) => {
  'Id': 'channel $number',
  'Name': name,
  'Type': 'TvChannel',
  'ChannelType': 'TV',
  'MediaType': 'Video',
  'ChannelNumber': number,
  'CurrentProgram': isOn == null ? null : {'Id': 'on $number', 'Name': isOn, 'Type': 'Program'},
  'UserData': {'IsFavorite': isFavorite},
};

Map<String, Object?> aPlaylist(String name, {bool isFavorite = false}) => {
  'Id': 'list $name',
  'Name': name,
  'SortName': plainName(name),
  'Type': 'Playlist',
  'MediaType': 'Audio',
  ..._heard(isFavorite: isFavorite),
};

/// What there is to watch, for a tree that is about music.
MediaVideos newVideos({required JellyfinClient client, required Library library, String userId = 'u1'}) {
  final logger = MemoryLogger();
  final store = MemoryStore();
  final profile = Profile(client: client, logger: logger);
  final liveTv = LiveTv(
    client: client,
    userId: userId,
    profile: profile,
    events: ServerEvents(client: client, connector: FakeLine(), logger: logger),
    logger: logger,
    now: () => DateTime.utc(2026, 2),
  );
  final home = Home(
    client: client,
    library: library,
    profile: profile,
    preferences: PersonPreferences(store, userId),
    logger: logger,
    liveTv: liveTv,
    kept: KeptViews(store: store, accountId: userId, isKnown: () => true),
  );
  return MediaVideos(client: client, library: library, liveTv: liveTv, findHome: () => home);
}
