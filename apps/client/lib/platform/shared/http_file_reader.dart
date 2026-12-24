import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// Fetches parts of files over HTTP.
class HttpFileReader implements FileReader {
  HttpFileReader({this.timeout = const Duration(seconds: 20)}) : _http = HttpClient()..connectionTimeout = timeout;

  /// Longest wait for the next bytes to come in. A large file may take longer than this as a whole.
  final Duration timeout;
  final HttpClient _http;

  @override
  bool isHere(Uri uri) => false;

  @override
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  }) async {
    try {
      final request = await _http.getUrl(uri);
      request.headers
        ..set(HttpHeaders.authorizationHeader, authorization)
        ..set(HttpHeaders.rangeHeader, 'bytes=$start-${end - 1}')
        // A part of a packed file would be of no use.
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(
        timeout,
        onTimeout: () {
          // The server may be busy for minutes, and would get another line with every new try.
          request.abort();
          throw TimeoutException(null);
        },
      );
      switch (response.statusCode) {
        case HttpStatus.partialContent:
          final range = _readRange(response.headers.value(HttpHeaders.contentRangeHeader));
          if (range == null) {
            throw const ServerUnreachable('An answer in parts does not say which part it is');
          }

          return FilePart(
            bytes: await _collect(response, limit: end - start),
            start: range.start,
            total: range.total,
          );
        case HttpStatus.ok when response.contentLength > wholeLimit:
          await _drop(response);
          throw const FileTooLarge();
        case HttpStatus.ok:
          final bytes = await _collect(response, limit: wholeLimit);
          return FilePart(bytes: bytes, start: 0, total: bytes.length);
        case HttpStatus.requestedRangeNotSatisfiable when start == 0:
          // Even the first byte is past the end, so the file is empty.
          await _drop(response);
          return FilePart(bytes: Uint8List(0), start: 0, total: 0);
        case final int status:
          await _drop(response);
          throw ApiException.fromStatus(status, uri.path);
      }
    } on IOException catch (error) {
      throw ServerUnreachable('$error');
    } on TimeoutException {
      throw ServerUnreachable('No answer within $timeout');
    }
  }

  Future<Uint8List> _collect(HttpClientResponse response, {required int limit}) async {
    final length = response.contentLength;
    // Leaving the loop early also ends the connection.
    if (length < 0 || length > limit) {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        bytes.add(chunk);
        if (bytes.length > limit) {
          throw const FileTooLarge();
        }
      }
      return bytes.takeBytes();
    }

    // Putting pieces together in the end would take twice the memory, which for a whole file is a lot.
    final bytes = Uint8List(length);
    var at = 0;
    await for (final chunk in response.timeout(timeout)) {
      bytes.setAll(at, chunk);
      at += chunk.length;
    }
    return bytes;
  }

  Future<void> _drop(HttpClientResponse response) => response.listen(null).cancel();

  static ({int start, int total})? _readRange(String? header) {
    final match = RegExp(r'^bytes (\d+)-\d+/(\d+)$').firstMatch(header ?? '');
    return match == null ? null : (start: int.parse(match[1]!), total: int.parse(match[2]!));
  }
}
