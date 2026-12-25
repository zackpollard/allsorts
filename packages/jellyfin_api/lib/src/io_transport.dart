import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'client.dart';

/// Above this size, decoding on the UI thread would drop frames on a TV.
const _backgroundDecodeBytes = 32 * 1024;
const _connectTimeout = Duration(seconds: 8);
const _responseTimeout = Duration(seconds: 30);

/// The year this was written in. A device that says it is earlier has never been told the time.
const _firstYear = 2026;

class IoTransport implements ApiTransport {
  IoTransport({
    HttpClient? client,
    Duration responseTimeout = _responseTimeout,
    DateTime Function() now = DateTime.now,
    this.onDate,
  }) : _client = client ?? HttpClient(),
       _patience = responseTimeout,
       _now = now {
    _client.connectionTimeout = _connectTimeout;
  }

  final HttpClient _client;
  final Duration _patience;
  final DateTime Function() _now;

  /// Told with every answer what time it is on the server.
  final void Function(DateTime date)? onDate;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    // The server may examine a channel for many minutes before it answers. Whoever hangs up meanwhile never learns what
    // to give back, and the tuner stays taken.
    final isOpening = request.uri.path.endsWith('/PlaybackInfo');
    var isConnected = false;
    final answer = _send(request, onConnected: () => isConnected = true);
    try {
      return await (isOpening ? answer : answer.timeout(_patience));
    } on TimeoutException {
      throw const ServerUnreachable('No answer in time');
    } on HttpException catch (error) {
      // Written out it names the whole address, with what someone searched for.
      throw ServerUnreachable(error.message, wasHeard: isConnected);
    } on IOException catch (error) {
      // There is no type of its own for this. A server that does not encrypt fails the handshake too.
      throw '$error'.contains('CERTIFICATE_VERIFY_FAILED')
          ? CertificateNotTrusted('$error', isClockUnset: _now().year < _firstYear)
          : ServerUnreachable('$error', wasHeard: isConnected);
    }
  }

  void close() => _client.close(force: true);

  Future<ApiResponse> _send(ApiRequest request, {required void Function() onConnected}) async {
    final outgoing = await _client.openUrl(request.method, request.uri);
    onConnected();
    request.headers.forEach(outgoing.headers.set);
    if (request.body case final Object body) {
      final (type, text) = body is PlainText
          ? (ContentType.parse(body.type), body.text)
          : (ContentType.json, jsonEncode(body));
      final bytes = utf8.encode(text);
      outgoing.headers.contentType = type;
      outgoing.contentLength = bytes.length;
      outgoing.add(bytes);
    }

    final response = await outgoing.close();
    if (response.headers.date case final DateTime date) {
      onDate?.call(date);
    }
    final builder = BytesBuilder(copy: false);
    await response.forEach(builder.add);
    final bytes = builder.takeBytes();
    final mimeType = response.headers.contentType?.mimeType;
    final landed = response.redirects.fold(request.uri, (uri, redirect) => uri.resolveUri(redirect.location));
    final redirectedTo = response.redirects.isEmpty ? null : landed;
    final cookies = _readCookies(response.headers);
    if (bytes.isEmpty || !(mimeType?.endsWith('json') ?? false)) {
      return ApiResponse(response.statusCode, null, redirectedTo, cookies, mimeType);
    }

    final decoded = bytes.length < _backgroundDecodeBytes ? _decode(bytes) : await Isolate.run(() => _decode(bytes));
    return ApiResponse(response.statusCode, decoded, redirectedTo, cookies, mimeType);
  }

  /// Not through [HttpClientResponse.cookies], which refuses whole answers for a value that servers do use.
  static Map<String, String> _readCookies(HttpHeaders headers) => {
    for (final header in headers[HttpHeaders.setCookieHeader] ?? const <String>[])
      if (RegExp(r'^\s*([^=;\s]+)\s*=\s*([^;]*)').firstMatch(header) case final match?)
        match[1]!: match[2]!.trimRight(),
  };

  static Object? _decode(Uint8List bytes) => utf8.decoder.fuse(json.decoder).convert(bytes);
}
