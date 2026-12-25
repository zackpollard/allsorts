import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// Fetches files of any length over HTTP. How long an answer may take is up to whoever asks, because a server can need
/// minutes for one.
class HttpFileSource implements FileSource {
  /// [timeout] is how long a line may take to be there.
  HttpFileSource({Duration timeout = const Duration(seconds: 20)}) : _http = HttpClient()..connectionTimeout = timeout;

  final HttpClient _http;

  @override
  Future<FileAnswer> open(Uri uri, {required String authorization, required int start}) => _ask(() async {
    final response = await _send('GET', uri, authorization: authorization, start: start);
    final HttpClientResponse(:statusCode, :contentLength, :headers) = response;
    final range = _range.firstMatch(headers.value(HttpHeaders.contentRangeHeader) ?? '');
    if (statusCode != HttpStatus.ok && statusCode != HttpStatus.partialContent) {
      _drop(response);
      return FileAnswer(statusCode: statusCode);
    }

    return FileAnswer(
      statusCode: statusCode,
      start: int.parse(range?[1] ?? '0'),
      total: range == null ? (contentLength < 0 ? null : contentLength) : int.tryParse(range[2]!),
      bytes: response.handleError(
        (Object error) => throw ServerUnreachable('$error'),
        test: (error) => error is IOException,
      ),
    );
  });

  @override
  Future<void> tell(String method, Uri uri, {required String authorization}) =>
      _ask(() async => _drop(await _send(method, uri, authorization: authorization)));

  Future<HttpClientResponse> _send(String method, Uri uri, {required String authorization, int start = 0}) async {
    final request = await _http.openUrl(method, uri);
    request.headers
      ..set(HttpHeaders.authorizationHeader, authorization)
      // Of a packed file nobody would know which byte is which.
      ..set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (start > 0) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
    }
    return request.close();
  }

  static Future<T> _ask<T>(Future<T> Function() question) async {
    try {
      return await question();
    } on IOException catch (error) {
      throw ServerUnreachable('$error');
    }
  }

  /// Reading what nobody wants could take as long as the file.
  static void _drop(HttpClientResponse response) =>
      unawaited(response.listen(null, onError: (Object _) {}, cancelOnError: true).cancel());

  static final _range = RegExp(r'^bytes (\d+)-\d+/(\d+|\*)$');
}
