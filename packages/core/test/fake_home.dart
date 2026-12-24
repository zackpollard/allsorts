import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fake_folder.dart';

Map<String, Object?> _stream(String type, String codec) => {'Type': type, 'Codec': codec, 'Index': 0};

/// A server with a small library, whose files are as long as it says.
class FakeHome implements ApiTransport {
  final items = <String, Map<String, Object?>>{};

  /// What each person has watched or marked, by `token/item`.
  final marks = <String, Map<String, Object?>>{};
  final playlists = <String, List<String>>{};
  final requests = <String>[];
  final source = FakeSource({});
  bool isAway = false;

  /// Whether the device is in the same network, so that nobody has to measure the line.
  bool isAtHome = true;

  /// The status for a path instead of an answer.
  final statuses = <String, int>{};
  Map<String, Object?> policy = {};
  DateTime Function() clock = () => DateTime.utc(2026);

  /// What an answer waits for.
  Future<void>? Function(ApiRequest request)? hold;

  List<String> to(String start) => [...requests.where((request) => request.startsWith(start))];

  /// [bytes] is the length of its file, for a title that has one.
  void add(Map<String, Object?> item, {int? bytes, String container = 'mkv'}) {
    final id = item['Id']! as String;
    final isHeard = const {'Audio', 'AudioBook'}.contains(item['Type']);
    items[id] = {
      'Name': id,
      'CanDownload': true,
      'RunTimeTicks': const Duration(minutes: 50).inTicks,
      if (bytes != null)
        'MediaSources': [
          {
            'Id': id,
            'Protocol': 'File',
            'Container': isHeard ? 'mp3' : container,
            'Size': bytes,
            'MediaStreams': isHeard ? [_stream('Audio', 'aac')] : [_stream('Video', 'h264'), _stream('Audio', 'aac')],
          },
        ],
      ...item,
    };
    if (bytes != null) {
      addFile('/Items/$id/Download', bytes);
    }
  }

  void addFile(String path, int bytes, {int seed = 0}) => source.files[path] = bytesOf(bytes, seed: seed);

  void addSeries({required int episodes, int bytes = 100}) {
    add({
      'Id': 'series',
      'Type': 'Series',
      'ImageTags': {'Primary': 'p'},
    });
    addFile('/Items/series/Images/Primary', 10);
    for (var season = 1; season <= 2; season++) {
      add({'Id': 'season$season', 'Type': 'Season', 'SeriesId': 'series', 'IndexNumber': season});
      for (var episode = 1; episode <= episodes; episode++) {
        add({
          'Id': 's${season}e$episode',
          'Type': 'Episode',
          'SeriesId': 'series',
          'SeriesPrimaryImageTag': 'p',
          'SeasonId': 'season$season',
          'ParentIndexNumber': season,
          'IndexNumber': episode,
        }, bytes: bytes);
      }
    }
  }

  void addAlbum(int songs, {int bytes = 100}) {
    add({
      'Id': 'album',
      'Type': 'MusicAlbum',
      'ImageTags': {'Primary': 'a'},
      'AlbumArtists': [
        {'Id': 'artist', 'Name': 'Artist'},
      ],
    });
    add({'Id': 'artist', 'Type': 'MusicArtist'});
    addFile('/Items/album/Images/Primary', 10);
    for (var song = 1; song <= songs; song++) {
      add({
        'Id': 'song$song',
        'Type': 'Audio',
        'AlbumId': 'album',
        'AlbumPrimaryImageTag': 'a',
        'IndexNumber': song,
        'AlbumArtists': [
          {'Id': 'artist', 'Name': 'Artist'},
        ],
      }, bytes: bytes);
    }
  }

  void mark(String id, Map<String, Object?> data, {String token = 'ann'}) =>
      marks['$token/$id'] = {...?marks['$token/$id'], ...data};

  Map<String, Object?> _describe(String id, String token) => {...items[id]!, 'UserData': _marksOf(id, token)};

  Map<String, Object?> _marksOf(String id, String token) => {
    'PlaybackPositionTicks': 0,
    'PlayCount': 0,
    'IsFavorite': false,
    'Played': false,
    'Key': 'key-$id',
    'ItemId': id,
    ...?marks['$token/$id'],
  };

  Map<String, Object?> _list(Iterable<String> ids, String token) => {
    'Items': [
      for (final id in ids)
        if (items.containsKey(id)) _describe(id, token),
    ],
    'TotalRecordCount': ids.length,
  };

  Iterable<String> _where(bool Function(Map<String, Object?> item) test) =>
      items.entries.where((entry) => test(entry.value)).map((entry) => entry.key);

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final ApiRequest(:method, :uri, :body, :headers) = request;
    requests.add('$method ${uri.path}${uri.hasQuery ? '?${Uri.decodeQueryComponent(uri.query)}' : ''}');
    await hold?.call(request);
    if (isAway) {
      throw const ServerUnreachable('gone');
    }

    if (statuses[uri.path] case final int status) {
      return ApiResponse(status);
    }

    final token = RegExp('Token="([^"]*)"').firstMatch(headers['Authorization']!)?[1];
    if (token == null) {
      return const ApiResponse(401);
    }

    final answer = _answer(method, uri, body, token);
    return answer == null ? const ApiResponse(404) : ApiResponse(answer is int ? answer : 200, answer);
  }

  Object? _answer(String method, Uri uri, Object? body, String token) {
    final query = uri.queryParameters;
    final all = uri.queryParametersAll;
    final segments = [if (method != 'GET') method, ...uri.pathSegments];
    switch (segments) {
      case ['Items'] when query.containsKey('ids'):
        return _list(all['ids']!, token);
      case ['Items'] when query.containsKey('parentId'):
        return _list(_where((item) => item['AlbumId'] == query['parentId']), token);
      case ['Items', final id]:
        return items.containsKey(id) ? _describe(id, token) : null;
      case ['Playlists', final id, 'Items']:
        final start = int.parse(query['startIndex'] ?? '0');
        return _list(playlists[id]!.skip(start).take(int.parse(query['limit'] ?? '1000')), token);
      case ['Shows', 'NextUp']:
        final episodes = _where((item) => item['SeriesId'] == query['seriesId'] && item['Type'] == 'Episode');
        return _list(episodes.where((id) => _marksOf(id, token)['Played'] != true).take(1), token);
      case ['Shows', final id, 'Episodes']:
        final episodes = _where(
          (item) =>
              item['Type'] == 'Episode' &&
              item['SeriesId'] == id &&
              (!query.containsKey('seasonId') || item['SeasonId'] == query['seasonId']),
        );
        return _list(episodes.skipWhile((id) => id != (query['startItemId'] ?? id)), token);
      case ['Videos', final id, 'AdditionalParts']:
        return _list(_where((item) => item['PartOf'] == id), token);
      case ['POST', 'Items', final id, 'PlaybackInfo'] when items.containsKey(id):
        final isWanted = (body! as Map<String, Object?>)['EnableDirectPlay'] == true;
        return {
          'PlaySessionId': 'session',
          'MediaSources': [
            for (final source in items[id]!['MediaSources']! as List<Object?>)
              {
                ...source! as Map<String, Object?>,
                'SupportsDirectPlay': isWanted,
                'SupportsTranscoding': true,
                if (!isWanted) 'TranscodingUrl': '/videos/$id/master.m3u8',
              },
          ],
        };
      case ['System', 'Endpoint']:
        return {'IsInNetwork': isAtHome};
      case ['Users', 'Me']:
        return {'Id': token, 'Policy': policy};
      case ['GetUtcTime']:
        final now = clock().toUtc().toIso8601String();
        return {'RequestReceptionTime': now, 'ResponseTransmissionTime': now};
      case ['UserItems', final id, 'UserData']:
        return items.containsKey(id) ? _marksOf(id, token) : null;
      case ['POST', 'UserItems', final id, 'UserData']:
        mark(id, (body! as Map<String, Object?>)..removeWhere((_, value) => value == null), token: token);
        return _marksOf(id, token);
      case ['DELETE', 'UserPlayedItems', final id]:
        mark(id, {'Played': false, 'PlayCount': 0, 'PlaybackPositionTicks': 0, 'LastPlayedDate': null}, token: token);
        return _marksOf(id, token);
      case ['POST', 'UserPlayedItems', final id]:
        mark(id, {'Played': true, 'PlaybackPositionTicks': 0}, token: token);
        return _marksOf(id, token);
      case ['POST' || 'DELETE', 'UserFavoriteItems', final id]:
        mark(id, {'IsFavorite': segments.first == 'POST'}, token: token);
        return _marksOf(id, token);
      case ['POST', 'Sessions', 'Playing', ...]:
        return 204;
      case _:
        return null;
    }
  }
}

final homeAddress = Uri.parse('http://home');

Account personOf(String name, {String server = 'srv', String? token}) =>
    Account(serverId: server, serverName: 'Home', userId: name, userName: name, token: token ?? name);
