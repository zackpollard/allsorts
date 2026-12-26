import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:core/core.dart';

import '../../constants.dart';

typedef _Answer = Future<void> Function(HttpResponse response, RelayAnswer answer);

/// What a player reads here.
class RelayAnswer {
  RelayAnswer(this._name, this._end);

  final String _name;
  final _watch = Stopwatch()..start();
  int _bytes = 0;

  /// Completes when nobody is to wait for the rest any more.
  final Completer<void> _end;

  bool get _isOver => _end.isCompleted;

  @override
  String toString() => '$_name for ${showSeconds(_watch.elapsed)} (${_bytes ~/ 1000} kB${_isOver ? ', hung up' : ''})';
}

String showSeconds(Duration time) => '${(time.inMilliseconds / 1000).toStringAsFixed(1)} s';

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

  /// Of all answers until the next offer.
  Completer<void> _end = Completer();

  /// What a player reads now.
  final answers = <RelayAnswer>{};

  /// Hears of each when it is over.
  void Function(RelayAnswer answer)? onAnswered;

  /// By their names. A list goes on naming those that were dropped until there is another one.
  final _pieces = <String, _Piece>{};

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
  Future<PieceAhead> fetch(Uri uri) async {
    final server = await _start();
    // Some players look at the end of the name.
    final name = '/${_newName()}.${uri.pathSegments.last.split('.').last}';
    return _pieces[name] = _Piece(address: _addressOf(server, name), fetch: () => _Fetch(_client.getUrl(uri)));
  }

  @override
  Future<Uri> offer(Future<String> Function() list) =>
      _offer((_) => {'.m3u8': (response, answer) => _writeList(response, list, answer)});

  @override
  Future<Uri> offerQualities(List<int> bitrates, Future<String?> Function(int bitrate) read) => _offer((name) {
    final text = [
      '#EXTM3U',
      // Each piece can be shown without the one before, so nothing has to come twice.
      '#EXT-X-INDEPENDENT-SEGMENTS',
      for (final bitrate in bitrates) ...['#EXT-X-STREAM-INF:BANDWIDTH=$bitrate', '$name/$bitrate.m3u8'],
    ].join('\n');
    return {
      '.m3u8': (response, answer) => _writeList(response, () async => text, answer),
      for (final bitrate in bitrates)
        '/$bitrate.m3u8': (response, answer) => _writeList(response, () => read(bitrate), answer),
    };
  });

  Future<Uri> _offer(Map<String, _Answer> Function(String name) make) async {
    final server = await _start();
    final name = '/${_newName()}';
    _offered = {for (final MapEntry(:key, :value) in make(name).entries) '$name$key': value};
    _pieces.removeWhere((_, piece) => piece.isDropped);
    if (_end.isCompleted) {
      _end = Completer();
    }
    return _addressOf(server, '$name.m3u8');
  }

  @override
  void hangUp() {
    if (!_end.isCompleted) {
      _end.complete();
    }
  }

  static Uri _addressOf(HttpServer server, String path) => Uri.http('${server.address.address}:${server.port}', path);

  Future<HttpServer> _start() async {
    try {
      return await (_server ??= _serve());
    } on IOException {
      _server = null;
      throw const PlayerException('This device offers no address of its own');
    }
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
    final HttpRequest(:response, uri: Uri(:path)) = request;
    final answer = RelayAnswer(path.endsWith('.m3u8') ? 'list' : 'piece', _end);
    final write = answer._isOver ? null : _offered[path] ?? _pieces[path]?.write;
    answers.add(answer);
    try {
      await (write ?? _refuse)(response, answer);
      await response.close();
    } finally {
      answers.remove(answer);
      onAnswered?.call(answer);
    }
  }

  static Future<void> _refuse(HttpResponse response, _) async => response.statusCode = HttpStatus.notFound;

  static Future<void> _writeList(HttpResponse response, Future<String?> Function() list, RelayAnswer answer) async {
    final text = await Future.any([list(), answer._end.future.then((_) => null)]);
    if (text == null) {
      return _refuse(response, answer);
    }

    answer._bytes = text.length;
    response.headers.contentType = _type;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.write(text);
  }
}

class _Piece implements PieceAhead {
  _Piece({required this.address, required _Fetch Function() fetch}) : _fetch = fetch, _kept = fetch();

  @override
  final Uri address;
  final _Fetch Function() _fetch;
  _Fetch? _kept;

  bool get isDropped => _kept == null;

  @override
  int get received => _kept?.received ?? 0;

  @override
  late final Future<void> whole = _kept!.whole;

  @override
  void drop() {
    _kept?.release();
    _kept = null;
  }

  /// One that broke off is fetched once more.
  Future<void> write(HttpResponse response, RelayAnswer answer) async {
    final kept = _kept;
    final piece = kept == null || kept.isBroken ? _fetch() : (kept..hold());
    try {
      final head = await Future.any([
        piece.head,
        answer._end.future.then((_) => throw const PlayerException('Hung up')),
      ]);
      response.headers.contentType = head.type;
      response.contentLength = head.length;
      // What has come goes on at once, however little it is.
      response.bufferOutput = false;
      await response.addStream(piece.readFor(answer));
    } on PlayerException {
      // Where the head has gone out already, whoever reads it sees that something is missing.
      if (piece.received == 0) {
        response.statusCode = HttpStatus.badGateway;
      }
    } finally {
      piece.release();
    }
  }
}

/// What the server hands out at an address, for more than one to read from its first byte on while it still comes.
class _Fetch {
  _Fetch(Future<HttpClientRequest> request) {
    head = _open(request)..ignore();
    whole = _read()..ignore();
  }

  late final Future<({ContentType? type, int length})> head;
  late final Future<void> whole;
  late final HttpClientResponse _response;
  final _parts = <List<int>>[];
  int received = 0;
  bool _isOver = false;
  Completer<void> _news = Completer();

  bool get isBroken => _isBroken;
  bool _isBroken = false;

  /// Whoever began it is one. It goes on for as long as there is any.
  int _holders = 1;

  void hold() => _holders++;

  void release() => _holders--;

  Future<({ContentType? type, int length})> _open(Future<HttpClientRequest> request) => _translate(() async {
    _response = await (await request.timeout(playlistLimit)).close().timeout(pieceLimit);
    if (_response.statusCode != HttpStatus.ok) {
      await _response.listen(null).cancel();
      throw PlayerException('The server answered ${_response.statusCode}');
    }
    return (type: _response.headers.contentType, length: _response.contentLength);
  });

  Future<void> _read() => _translate(() async {
    try {
      await head;
      await for (final part in _response.timeout(playlistLimit)) {
        if (_holders == 0) {
          break;
        }

        _parts.add(part);
        received += part.length;
        _tell();
      }
    } on Exception {
      _isBroken = true;
      rethrow;
    } finally {
      _isOver = true;
      _tell();
    }
  });

  static Future<T> _translate<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on IOException {
      throw const PlayerException('The server broke off');
    } on TimeoutException {
      throw const PlayerException('The server takes too long to answer');
    }
  }

  void _tell() {
    _news.complete();
    _news = Completer();
  }

  Stream<List<int>> readFor(RelayAnswer answer) async* {
    for (var next = 0; !answer._isOver && (next < _parts.length || !_isOver);) {
      if (next < _parts.length) {
        final part = _parts[next++];
        answer._bytes += part.length;
        yield part;
      } else {
        await Future.any([_news.future, answer._end.future]);
      }
    }
    if (!answer._isOver) {
      await whole;
    }
  }
}
