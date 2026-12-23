import 'dart:async';
import 'dart:io';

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
  static const _cutAt = 0.5;

  static final _playlist = ContentType('application', 'vnd.apple.mpegurl');

  final HttpServer _server;
  final Directory _files;
  final String scheme;
  bool _isCut = false;

  /// How many pieces there are by now of the video that is still being made.
  int pieces = 3;

  Uri find(String name) => Uri(scheme: scheme, host: _server.address.host, port: _server.port, path: name);

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final name = request.uri.pathSegments.single;
    final file = File('${_files.path}/${name == cut ? 'film.mkv' : name}');
    if (name == silent) {
      return;
    }

    if (!file.existsSync() || (name == cut && _isCut)) {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }

    return name.endsWith('.m3u8') ? _sendList(request, file) : _send(request, file, isCut: name == cut);
  }

  /// As servers do, with every piece so far and without an end until all of them are there.
  Future<void> _sendList(HttpRequest request, File file) async {
    final lines = await file.readAsLines();
    final last = lines.lastIndexOf('live${pieces - 1}.ts');
    request.response.headers.contentType = _playlist;
    request.response.write(lines.take(last < 0 ? lines.length : last + 1).join('\n'));
    await request.response.close();
  }

  Future<void> _send(HttpRequest request, File file, {required bool isCut}) async {
    final length = file.lengthSync();
    final range = RegExp(r'bytes=(\d+)-').firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    final from = range == null ? 0 : int.parse(range[1]!);
    final response = request.response
      ..statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent
      ..contentLength = length - from
      ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (range != null) {
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $from-${length - 1}/$length');
    }
    if (!isCut) {
      await response.addStream(file.openRead(from));
      return response.close();
    }

    _isCut = true;
    final socket = await response.detachSocket();
    await socket.addStream(file.openRead(from, (length * _cutAt).round()));
    socket.destroy();
  }
}
