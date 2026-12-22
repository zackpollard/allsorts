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

/// The server may examine a channel for more than a minute before it answers. Whoever hangs up meanwhile never
/// learns what to give back, and the tuner stays taken.
const _openingTimeout = Duration(minutes: 3);

class IoTransport implements ApiTransport {
  IoTransport({
    HttpClient? client,
    Duration responseTimeout = _responseTimeout,
    Duration openingTimeout = _openingTimeout,
  }) : _client = client ?? HttpClient(),
       _patience = responseTimeout,
       _openingPatience = openingTimeout {
    _client.connectionTimeout = _connectTimeout;
  }

  final HttpClient _client;
  final Duration _patience;
  final Duration _openingPatience;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final isOpening = request.uri.path.endsWith('/PlaybackInfo');
    try {
      return await _send(request).timeout(isOpening ? _openingPatience : _patience);
    } on TimeoutException {
      throw const ServerUnreachable('No answer in time');
    } on IOException catch (error) {
      // There is no type of its own for this. A server that does not encrypt fails the handshake too.
      throw '$error'.contains('CERTIFICATE_VERIFY_FAILED')
          ? CertificateNotTrusted('$error')
          : ServerUnreachable('$error');
    }
  }

  void close() => _client.close(force: true);

  Future<ApiResponse> _send(ApiRequest request) async {
    final outgoing = await _client.openUrl(request.method, request.uri);
    request.headers.forEach(outgoing.headers.set);
    if (request.body case final Object body) {
      final bytes = utf8.encode(jsonEncode(body));
      outgoing.headers.contentType = ContentType.json;
      outgoing.contentLength = bytes.length;
      outgoing.add(bytes);
    }

    final response = await outgoing.close();
    final builder = BytesBuilder(copy: false);
    await response.forEach(builder.add);
    final bytes = builder.takeBytes();
    final isJson = response.headers.contentType?.mimeType.endsWith('json') ?? false;
    final landed = response.redirects.fold(request.uri, (uri, redirect) => uri.resolveUri(redirect.location));
    final redirectedTo = response.redirects.isEmpty ? null : landed;
    if (bytes.isEmpty || !isJson) {
      return ApiResponse(response.statusCode, null, redirectedTo);
    }

    final decoded = bytes.length < _backgroundDecodeBytes ? _decode(bytes) : await Isolate.run(() => _decode(bytes));
    return ApiResponse(response.statusCode, decoded, redirectedTo);
  }

  static Object? _decode(Uint8List bytes) => utf8.decoder.fuse(json.decoder).convert(bytes);
}
