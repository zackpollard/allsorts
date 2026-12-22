import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

/// Offers our own lists to the player on an address only this device can reach.
class LoopbackRelay implements PlaylistRelay {
  static const _timeout = Duration(seconds: 10);
  static final _type = ContentType('application', 'vnd.apple.mpegurl');

  final _client = HttpClient()..connectionTimeout = _timeout;
  Future<HttpServer>? _server;
  Future<String> Function()? _list;
  int _offers = 0;

  @override
  Future<String> read(Uri uri) async {
    try {
      return await _get(uri).timeout(_timeout);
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
      throw PlayerException('The server answered ${response.statusCode}');
    }

    return utf8.decodeStream(response);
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
