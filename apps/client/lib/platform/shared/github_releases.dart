import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

import '../../constants.dart';

/// The releases of this app on GitHub, asked for as anybody can open them in a browser.
///
/// Every copy asks in the same words, and says nothing about the device or whoever uses it: no version, no language, no
/// cookie that an answer brought. GitHub's API would answer too, but only sixty times an hour for everything behind one
/// address.
class GithubReleases implements ReleasePage {
  GithubReleases({Uri? page, this.trust, this.timeout = const Duration(seconds: 20)})
    : _page = page ?? Uri.parse(releasesPage);

  final Uri _page;

  /// Null for what the device trusts.
  final SecurityContext? trust;

  /// Longest wait for the next bytes to come in.
  final Duration timeout;

  static const _maxRedirects = 5;

  /// What is written about a release takes less than a hundredth of this.
  static const _maxDescription = 64 * 1024;

  @override
  Future<Release?> findNewest() async {
    final bytes = <int>[];
    try {
      await for (final chunk in _fetch('latest/download/newest.json')) {
        bytes.addAll(chunk);
        if (bytes.length > _maxDescription) {
          throw const ReleasesUnavailable('What is written about the release is too long');
        }
      }
    } on _NothingThere {
      return null;
    }

    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const ReleasesUnavailable('What is written about the release cannot be read');
    }
    return Release.read(json) ?? (throw const ReleasesUnavailable('Nothing says which release this is'));
  }

  @override
  Stream<List<int>> open(Release release, String name) => _fetch('download/v${release.version}/$name');

  /// The line ends with the stream, whether or not somebody listened until the end.
  Stream<List<int>> _fetch(String path) async* {
    final http = HttpClient(context: trust)
      ..connectionTimeout = timeout
      ..userAgent = appName;
    try {
      await for (final chunk in (await _get(http, Uri.parse('$_page/$path'))).timeout(timeout)) {
        yield chunk;
      }
    } on IOException catch (error) {
      throw ReleasesUnavailable('$error');
    } on TimeoutException {
      throw ReleasesUnavailable('No answer within $timeout');
    } finally {
      http.close(force: true);
    }
  }

  Future<HttpClientResponse> _get(HttpClient http, Uri start) async {
    var uri = start;
    for (var i = 0; i <= _maxRedirects; i++) {
      if (!uri.isScheme('https')) {
        throw const ReleasesUnavailable('The way there is not encrypted');
      }

      final request = await http.getUrl(uri);
      // Its size is known as it is, not packed.
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      request.followRedirects = false;
      final response = await request.close().timeout(timeout);
      if (response.statusCode == HttpStatus.ok) {
        return response;
      }
      if (response.statusCode == HttpStatus.notFound) {
        throw const _NothingThere();
      }

      final next = response.isRedirect ? response.headers.value(HttpHeaders.locationHeader) : null;
      uri = next == null
          ? throw ReleasesUnavailable('The page answered with ${response.statusCode}')
          : uri.resolve(next);
    }
    throw const ReleasesUnavailable('The page leads from one address to the next');
  }
}

class _NothingThere extends ReleasesUnavailable {
  const _NothingThere() : super('There is nothing at this address');
}
