import 'dart:convert';
import 'dart:io';

typedef _Json = Map<String, Object?>;

const _ticks = 10 * 1000 * 1000;

_Json newTitle(
  String id, {
  String type = 'Movie',
  Duration length = const Duration(minutes: 12),
  String container = 'mkv',
  String video = 'h264',
  String range = 'SDR',
  List<String> sounds = const ['aac'],
  List<String> subtitles = const [],
  String? group,
}) => {
  'Id': id,
  'Name': 'Title $id',
  'Type': type,
  'RunTimeTicks': length.inSeconds * _ticks,
  'SeasonId': group,
  'AlbumId': group,
  'MediaSources': [
    {
      'Container': container,
      'MediaStreams': [
        {'Type': 'Video', 'Codec': video, 'VideoRangeType': range, 'Index': 0},
        for (final (index, codec) in sounds.indexed) {'Type': 'Audio', 'Codec': codec, 'Index': 1 + index},
        for (final (index, codec) in subtitles.indexed)
          {
            'Type': 'Subtitle',
            'Codec': codec,
            'IsTextSubtitleStream': codec != 'PGSSUB',
            'Index': 1 + sounds.length + index,
          },
      ],
    },
  ],
};

/// As much of a Jellyfin server as a walk asks for.
class PretendedServer {
  PretendedServer._(this._server) {
    _server.listen(_answer);
  }

  /// Is only found at [address].
  static Future<PretendedServer> start(List<_Json> titles, {String address = '127.0.0.1'}) async =>
      PretendedServer._(await HttpServer.bind(address, 0))
        .._titles.addAll({for (final title in titles) title['Id']! as String: title});

  final HttpServer _server;
  final _titles = <String, _Json>{};
  bool hasQuickConnect = true;

  /// Told what it was asked for, once that is done and before anybody has the answer.
  void Function(String what) onAsked = (_) {};

  /// Hears everything and answers nothing.
  bool isStuck = false;

  /// What it knows about who has seen what.
  final places = <String, _Json>{};

  /// The ones that still open it.
  final tokens = <String>{};
  _Json? _playing;
  int _signedIn = 0;

  String get address => 'http://${_server.address.address}:${_server.port}';

  Future<void> stop() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    if (isStuck) {
      return;
    }

    final text = await utf8.decodeStream(request);
    final token = RegExp('Token="([^"]*)"').firstMatch(request.headers.value('Authorization') ?? '')?.group(1);
    final isOpen = const {
      'AuthenticateByName',
      'Initiate',
      'AuthenticateWithQuickConnect',
    }.contains(request.uri.pathSegments.last);
    final answer = isOpen || tokens.contains(token)
        ? _do(request, text.isEmpty ? const {} : jsonDecode(text) as _Json, token)
        : null;
    onAsked(request.uri.pathSegments.last);
    request.response
      ..statusCode = answer == null ? HttpStatus.unauthorized : HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(answer));
    await request.response.close();
  }

  Object? _do(HttpRequest request, _Json body, String? token) {
    const done = <String, Object?>{};
    switch ((request.method, request.uri.pathSegments)) {
      case (_, ['Users', 'AuthenticateByName' || 'AuthenticateWithQuickConnect']):
        return _signIn();
      case (_, ['QuickConnect', 'Initiate']):
        return hasQuickConnect ? {'Code': '123456', 'Secret': 'secret'} : null;
      case (_, ['QuickConnect', 'Authorize']):
        return true;
      case (_, ['Sessions', 'Logout']):
        tokens.remove(token);
        return done;
      case ('GET', ['Items']):
        return _list(request.uri.queryParametersAll['includeItemTypes'] ?? const []);
      case ('GET', ['Items', final id]):
        return _titles[id];
      case ('POST', ['Items', final id, 'PlaybackInfo']):
        final tracks = {
          for (final name in ['Audio', 'Subtitle'])
            if (body['MediaSourceId'] != null) '${name}StreamIndex': '${body['${name}StreamIndex'] ?? ''}',
        };
        final stream = Uri(path: '/videos/$id/master.m3u8', queryParameters: {...tracks, 'ApiKey': token});
        return {
          'MediaSources': [
            {'Id': id, 'TranscodingUrl': '$stream'},
          ],
        };
      case ('GET', ['UserItems', final id, 'UserData']):
        return places[id] ?? const {'PlaybackPositionTicks': 0, 'Played': false};
      case ('POST', ['UserItems', final id, 'UserData']):
        return places[id] = {...?places[id], ...body};
      case ('DELETE', ['UserPlayedItems', final id]):
        places.remove(id);
        return done;
      case ('GET', ['Sessions']):
        return [?_playing];
      case ('POST', ['Sessions', 'Playing', ...final rest]):
        final id = body['ItemId']! as String;
        _playing = {
          'Client': 'Chromecast',
          'DeviceName': 'Cast try',
          'UserId': 'someone',
          'ApplicationVersion': '1.3.2',
          'PlayState': body,
          if (rest.firstOrNull != 'Stopped') 'NowPlayingItem': _titles[id],
        };
        places[id] = {
          'PlaybackPositionTicks': body['PositionTicks'],
          'Played': false,
          'LastPlayedDate': '2026-12-24T12:00:00Z',
        };
        return done;
      default:
        return null;
    }
  }

  _Json _list(List<String> types) => {
    'Items': [
      for (final title in _titles.values)
        if (types.contains(title['Type'])) title,
    ],
  };

  _Json _signIn() {
    final token = 'a-secret-token-${++_signedIn}';
    tokens.add(token);
    return {
      'AccessToken': token,
      'User': {
        'Id': 'someone',
        'ServerId': 'server',
        'Configuration': {'CastReceiverId': 'F007D354'},
      },
    };
  }
}
