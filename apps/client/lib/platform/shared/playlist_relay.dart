import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:core/core.dart';

import '../../constants.dart';

typedef _Answer = Future<void> Function(HttpResponse response);

/// Offers our own lists to the player on an address only this device can reach.
class LoopbackRelay implements PlaylistRelay {
  static final _type = ContentType('application', 'vnd.apple.mpegurl');
  static final _random = Random.secure();
  static const _nameBytes = 16;

  final _client = HttpClient()
    ..connectionTimeout = playlistLimit
    ..userAgent = videoAgent;
  Future<HttpServer>? _server;
  Map<String, _Answer> _offered = const {};

  @override
  Future<String> read(Uri uri, {Duration limit = playlistLimit}) => _ask(() => _get(uri), limit: limit);

  @override
  Future<String?> readFrom(Uri uri, int from) => _ask(() async {
    final part = await _getPart(uri, 'bytes=$from-');
    return part == null ? null : await utf8.decodeStream(part);
  });

  @override
  Future<int?> getSize(Uri uri) => _ask(() => _getSize(uri));

  Future<T> _ask<T>(Future<T> Function() question, {Duration limit = playlistLimit}) async {
    try {
      return await question().timeout(limit);
    } on IOException {
      throw const PlayerException('The server does not answer');
    } on TimeoutException {
      throw const PlayerException('The server takes too long to answer');
    } on FormatException {
      throw const PlayerException('The server sent something else than a list');
    }
  }

  Future<String> _get(Uri uri) async {
    final response = await (await _client.getUrl(uri)).close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw StreamRefused('The server answered ${response.statusCode}');
    }

    return utf8.decodeStream(response);
  }

  /// Fetches the first byte only. With it comes how many there are, and the server takes no notice otherwise.
  Future<int?> _getSize(Uri uri) async {
    final part = await _getPart(uri, 'bytes=0-0');
    await part?.drain<void>();
    return int.tryParse(part?.headers.value(HttpHeaders.contentRangeHeader)?.split('/').last ?? '');
  }

  /// Null when the server does not hand out parts, or has nothing there.
  Future<HttpClientResponse?> _getPart(Uri uri, String range) async {
    final request = await _client.getUrl(uri);
    request.headers.set(HttpHeaders.rangeHeader, range);
    final response = await request.close();
    if (response.statusCode == HttpStatus.partialContent) {
      return response;
    }

    // Whatever comes instead may be large. Not listening ends the connection.
    await response.listen(null).cancel();
    return null;
  }

  @override
  Future<Uri> offer(Future<String> Function() list) =>
      _offer((_) => {'.m3u8': (response) => _writeList(response, list)});

  @override
  Future<Uri> offerQualities(List<int> bitrates, Future<String?> Function(int bitrate) read) => _offer((name) {
    final text = [
      '#EXTM3U',
      // Each piece can be shown without the one before, so nothing has to come twice.
      '#EXT-X-INDEPENDENT-SEGMENTS',
      for (final bitrate in bitrates) ...['#EXT-X-STREAM-INF:BANDWIDTH=$bitrate', '$name/$bitrate.m3u8'],
    ].join('\n');
    return {
      '.m3u8': (response) => _writeList(response, () async => text),
      for (final bitrate in bitrates) '/$bitrate.m3u8': (response) => _writeList(response, () => read(bitrate)),
    };
  });

  Future<Uri> _offer(Map<String, _Answer> Function(String name) make) async {
    final HttpServer server;
    try {
      server = await (_server ??= _serve());
    } on IOException {
      _server = null;
      throw const PlayerException('This device offers no address of its own');
    }

    final name = '/${_newName()}';
    _offered = {for (final MapEntry(:key, :value) in make(name).entries) '$name$key': value};
    return Uri.http('${server.address.address}:${server.port}', '$name.m3u8');
  }

  /// The lists hold the token of whoever is signed in, and every app on this device may ask here, so nobody can guess it. It
  /// is a new one each time, because players keep what they have read under an old one.
  static String _newName() =>
      [for (var byte = 0; byte < _nameBytes; byte++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  Future<HttpServer> _serve() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_answer(request).onError<Exception>((_, _) {})));
    return server;
  }

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    await (_offered[request.uri.path] ?? _refuse)(response);
    await response.close();
  }

  static Future<void> _refuse(HttpResponse response) async => response.statusCode = HttpStatus.notFound;

  static Future<void> _writeList(HttpResponse response, Future<String?> Function() list) async {
    final text = await list();
    if (text == null) {
      return _refuse(response);
    }

    response.headers.contentType = _type;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.write(text);
  }
}
