import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Hands out the videos of `tool/make_test_videos.sh`, and misbehaves where a test wants that.
class VideoServer {
  VideoServer._(this._server, this._files, {this.scheme = 'http'}) {
    // A handshake that a player breaks off is an error here as well.
    _server.listen((request) => _answer(request).onError<IOException>((_, _) {}), onError: (_) {});
  }

  static Future<VideoServer> start(Directory files) async =>
      VideoServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), files);

  /// One with a certificate that nobody vouches for.
  static Future<VideoServer> startUntrusted(Directory files) async {
    final context = SecurityContext()
      ..useCertificateChain('${files.path}/certificate.pem')
      ..usePrivateKey('${files.path}/key.pem');
    return VideoServer._(await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context), files, scheme: 'https');
  }

  /// Never answers.
  static const silent = 'silent';

  /// Ends the connection halfway through a film, and has no more of it after that.
  static const cut = 'cut.mkv';

  /// Ends the connection halfway through a film, and goes on when it is asked again.
  static const interrupted = 'interrupted.mkv';

  /// Falls silent halfway through a film, without ending the connection. What comes before that takes two seconds.
  static const stalled = 'stalled.mkv';

  static final _playlist = ContentType('application', 'vnd.apple.mpegurl');

  final HttpServer _server;
  final Directory _files;
  final String scheme;

  /// How many pieces there are by now of the video that is still being made.
  int pieces = 3;

  Uri find(String name) => Uri(scheme: scheme, host: _server.address.host, port: _server.port, path: name);

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final name = request.uri.pathSegments.single;
    final stopsHalfway = const {cut, interrupted, stalled}.contains(name);
    final file = File('${_files.path}/${stopsHalfway ? 'film.mkv' : name}');
    if (name == silent) {
      return;
    }

    if (!file.existsSync()) {
      return _refuse(request);
    }

    if (name.endsWith('.m3u8')) {
      return _sendList(request, file);
    }

    final range = RegExp(r'bytes=(\d+)-').firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    final from = range == null ? 0 : int.parse(range[1]!);
    final (length, half) = (file.lengthSync(), file.lengthSync() ~/ 2);
    if (name == cut && from == half) {
      return _refuse(request);
    }

    final response = request.response
      ..statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent
      ..contentLength = length - from
      ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (range != null) {
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $from-${length - 1}/$length');
    }
    if (stopsHalfway && from < half) {
      return _sendPart(response, file.readAsBytesSync().sublist(from, half), isLast: name == stalled);
    }

    await response.addStream(file.openRead(from));
    return response.close();
  }

  Future<void> _refuse(HttpRequest request) {
    request.response.statusCode = HttpStatus.notFound;
    return request.response.close();
  }

  /// As servers do, with every piece so far and without an end until all of them are there.
  Future<void> _sendList(HttpRequest request, File file) async {
    final lines = await file.readAsLines();
    final last = lines.lastIndexOf('live${pieces - 1}.ts');
    request.response.headers.contentType = _playlist;
    request.response.write(lines.take(last < 0 ? lines.length : last + 1).join('\n'));
    await request.response.close();
  }

  /// Less than was announced. When it [isLast] it comes bit by bit, and the player waits for more.
  Future<void> _sendPart(HttpResponse response, Uint8List part, {required bool isLast}) async {
    final socket = await response.detachSocket();
    // The player may leave at any time.
    socket.done.ignore();
    if (!isLast) {
      socket.add(part);
      return socket.close();
    }

    const bits = 20;
    for (var bit = 0; bit < bits; bit++) {
      socket.add(part.sublist(part.length * bit ~/ bits, part.length * (bit + 1) ~/ bits));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
