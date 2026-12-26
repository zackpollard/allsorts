import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_folder.dart';
import 'fake_pieces.dart';
import 'fake_time.dart';
import 'fakes.dart';

Map<String, Object?> _stream(String type, String codec) => {'Type': type, 'Codec': codec, 'Index': 0};

/// A file in Windows Media, which nothing here plays without the server.
Map<String, Object?> wmvOf(String id, int bytes, {Map<String, Object?> picture = const {'Codec': 'h264'}}) => {
  'Id': id,
  'Protocol': 'File',
  'Container': 'wmv',
  'Size': bytes,
  'MediaStreams': [
    {'Type': 'Video', 'Index': 0, 'BitRate': 1000, ...picture},
    {'Type': 'Audio', 'Codec': 'wmav2', 'Index': 1, 'Channels': 2, 'Language': 'eng'},
    {'Type': 'Audio', 'Codec': 'wmav2', 'Index': 2, 'Channels': 2, 'Language': 'deu'},
  ],
  'DefaultAudioStreamIndex': 1,
};

/// A server with a small library, whose files are as long as it says.
class FakeHome implements ApiTransport, FileReader {
  final items = <String, Map<String, Object?>>{};

  /// What each person has watched or marked, by `token/item`.
  final marks = <String, Map<String, Object?>>{};
  final playlists = <String, List<String>>{};

  /// In libraries that nobody here may see. A list by IDs has them all the same.
  final hidden = <String>{};
  final requests = <String>[];
  final source = FakeConversions();
  bool isAway = false;

  /// Whether the device is in the same network, so that nobody has to measure the line.
  bool isAtHome = true;

  /// The status for a path instead of an answer.
  final statuses = <String, int>{};
  Map<String, Object?> policy = {};
  DateTime Function() clock = () => DateTime.utc(2026);

  /// Codecs to which it converts nothing, by the will of its owner.
  final switchedOff = <String>{};

  /// What somebody asked the versions of.
  final lists = <Uri>[];

  int _sessions = 0;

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

  @override
  bool isHere(Uri uri) => false;

  /// The versions of a film, of which there is one: in the first codec that is not switched off.
  @override
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  }) async {
    lists.add(uri);
    final asked = uri.queryParameters;
    final codec = asked['VideoCodec']!.split(',').firstWhere((codec) => !switchedOff.contains(codec));
    final width = int.parse(asked['MaxWidth'] ?? '1920');
    final text =
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=${asked['VideoBitrate'] ?? 1},'
        'CODECS="${const {'h264': 'avc1.64', 'hevc': 'hvc1.1', 'av1': 'av01.0'}[codec]},mp4a.40.2",'
        'RESOLUTION=${width}x${width * 9 ~/ 16}\nmain.m3u8\n';
    return FilePart(bytes: utf8.encode(text), start: 0, total: text.length);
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
        return items.containsKey(id) && !hidden.contains(id) ? _describe(id, token) : null;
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
        final question = body! as Map<String, Object?>;
        final isWanted = question['EnableDirectPlay'] == true;
        final (:mediaSourceId, :audioIndex) = (
          mediaSourceId: question['MediaSourceId'],
          audioIndex: question['AudioStreamIndex'],
        );
        return {
          'PlaySessionId': 'session',
          'MediaSources': [
            for (final source in (items[id]!['MediaSources']! as List<Object?>).cast<Map<String, Object?>>())
              if (source['Id'] == mediaSourceId)
                {
                  ...source,
                  'SupportsDirectPlay': isWanted,
                  'SupportsTranscoding': true,
                  if (!isWanted)
                    'TranscodingUrl':
                        '/videos/$id/master.m3u8?DeviceId=test&MediaSourceId=$mediaSourceId${_readWish(question)}'
                        '&AudioStreamIndex=$audioIndex&AudioBitrate=8000&PlaySessionId=${++_sessions}&ApiKey=$token&Tag=t',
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
        return items.containsKey(id) && !hidden.contains(id) ? _marksOf(id, token) : null;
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
      case ['POST', 'Sessions', 'Playing']:
        final id = (body! as Map<String, Object?>)['ItemId']! as String;
        mark(id, {'PlayCount': (_marksOf(id, token)['PlayCount']! as int) + 1}, token: token);
        return 204;
      case ['POST', 'Sessions', 'Playing', _]:
        return 204;
      case _:
        return null;
    }
  }
}

/// What a question says of the picture. The codecs are in the order in which they are wished for.
String _readWish(Map<String, Object?> question) {
  final most = question['MaxStreamingBitrate']! as int;
  final profile = question['DeviceProfile']! as Map<String, Object?>;
  final wish = (profile['TranscodingProfiles']! as List<Object?>).first! as Map<String, Object?>;
  final isNew = question['AllowVideoStreamCopy'] == false;
  return [
    '',
    'VideoCodec=${isNew ? wish['VideoCodec'] : 'h264,hevc'}',
    if (most < copyBitrate) 'VideoBitrate=${most - 8000}',
    if (isNew) 'AllowVideoStreamCopy=false',
  ].join('&');
}

final homeAddress = Uri.parse('http://home');

Account personOf(String name, {String server = 'srv', String? token}) =>
    Account(serverId: server, serverName: 'Home', userId: name, userName: name, token: token ?? name);

/// People on one device, with a folder that outlives the app.
class DownloadsContext {
  DownloadsContext._(this.home, this.folder, this.store, this.time);

  static Future<DownloadsContext> start({List<String> people = const ['ann']}) async {
    final ctx = DownloadsContext._(FakeHome(), MemoryFolder(), MemoryStore(), FakeTime());
    ctx.home.clock = () => ctx.time.now();
    for (final name in people) {
      await ctx.accounts.signIn(personOf(name), address: homeAddress);
    }
    return ctx;
  }

  final FakeHome home;
  final MemoryFolder folder;
  final MemoryStore store;
  final FakeTime time;
  final logger = MemoryLogger();
  final device = DevicePreferences(MemoryStore());

  /// How far the clock of the device is off.
  Duration off = Duration.zero;
  PlaybackCapabilities capabilities = const PlaybackCapabilities(
    containers: ['mkv', 'mp4'],
    video: [VideoSupport(codec: 'h264')],
    audioCodecs: ['aac'],
    segmentFormat: SegmentFormat.ts,
    segmentVideoCodecs: ['h264'],
    segmentAudioCodecs: ['aac'],
  );
  FindSound? findSound;
  late var _lease = FolderLease(folder);
  late AccountStore accounts = AccountStore(store);
  late Fetcher fetcher = newFetcher();
  late Downloads downloads = newDownloads();

  DateTime now() => time.now().add(off);

  PlainFetcher newFetcher() => PlainFetcher(folder: _lease, source: home.source, logger: logger, now: now);

  Downloads newDownloads() => Downloads(
    accounts: accounts,
    newClient: newClient,
    folder: _lease,
    fetcher: fetcher,
    files: home,
    store: store,
    findCapabilities: () => capabilities,
    device: device,
    logger: logger,
    now: now,
    findSound: (account, item, file) => findSound?.call(account, item, file),
  );

  JellyfinClient newClient(ServerRoute route, {String? token}) => JellyfinClient(
    route: route,
    identity: const ClientIdentity(client: 'test', version: '1', device: 'test', deviceId: 'test'),
    transport: home,
    token: token,
  );

  /// The device ends the app, in the middle of whatever it does, and someone opens it again.
  Future<void> restart() async {
    _lease.isOver = true;
    await time.pass(const Duration(milliseconds: 1));
    _lease = FolderLease(folder);
    accounts = AccountStore(store);
    fetcher = newFetcher();
    downloads = newDownloads();
    await open();
  }

  Future<void> open() => run(downloads.open);

  PersonDownloads of([String name = 'ann']) => downloads.of(accounts.find('srv/$name')!);

  HereClient clientOf([String name = 'ann']) => HereClient(
    client: newClient(accounts.addressesOf('srv')!, token: name),
    here: of(name),
    downloads: downloads,
    logger: logger,
    now: now,
  );

  /// Runs [body] with the clock of the test, and waits for what it starts.
  Future<T> run<T>(Future<T> Function() body) async {
    final result = await time.run(body);
    await pumpEventQueue(times: 100);
    return result;
  }

  Future<void> take(
    String id, {
    DownloadKind kind = DownloadKind.title,
    String by = 'ann',
    bool? mayCost,
    Quality quality = Quality.best,
  }) => run(() async {
    final person = of(by);
    await person.add(await person.look(BaseItemDto(home.items[id]!), kind, quality: quality), mayCost: mayCost);
  });

  /// The files that are whole, without what else belongs to a title.
  Set<String> get files => {
    for (final name in folder.files.keys)
      if (RegExp(r'\.(mkv|mp4|mp3|epub)$').hasMatch(name)) name,
  };

  Map<String, Object?> readWish(String name) =>
      jsonDecode(utf8.decode(folder.files.entries.singleWhere((entry) => entry.key.contains(name)).value))
          as Map<String, Object?>;

  Uint8List? file(String name) => folder.files[name];
}
