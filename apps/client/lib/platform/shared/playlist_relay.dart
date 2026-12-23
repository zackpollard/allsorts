import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

import '../../constants.dart';

/// Offers our own lists to the player on an address only this device can reach.
class LoopbackRelay implements PlaylistRelay {
  static final _type = ContentType('application', 'vnd.apple.mpegurl');

  final _client = HttpClient()
    ..connectionTimeout = playlistLimit
    ..userAgent = videoAgent;
  Future<HttpServer>? _server;
  Future<String> Function()? _list;
  int _offers = 0;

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
  Future<Uri> offer(Future<String> Function() list) async {
    final HttpServer server;
    try {
      server = await (_server ??= _serve());
    } on IOException {
      _server = null;
      throw const PlayerException('This device offers no address of its own');
    }

    _list = list;
    // A new name each time: players keep what they have read under an old one.
    return Uri.http('${server.address.address}:${server.port}', _pathOf(++_offers));
  }

  Future<HttpServer> _serve() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_answer(request).onError<Exception>((_, _) {})));
    return server;
  }

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final list = request.uri.path == _pathOf(_offers) ? _list : null;
    if (list == null) {
      response.statusCode = HttpStatus.notFound;
    } else {
      final text = await list();
      response.headers.contentType = _type;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      response.write(text);
    }
    await response.close();
  }

  static String _pathOf(int offer) => '/$offer.m3u8';
}
