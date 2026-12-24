import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/platform/shared/github_releases.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the page answers to one path.
typedef _Answer = FutureOr<void> Function(HttpRequest request);

void main() {
  const newest = '/releases/latest/download/newest.json';
  const file = '/releases/download/v0.2.0/allsorts-0.2.0.apk';
  const release = Release(version: VersionNumber(0, 2, 0));
  final described = {
    'version': '0.2.0',
    'news': 'Films start sooner.',
    'files': {
      'allsorts-0.2.0.apk': {'size': 3000, 'sha256': 'a' * 64},
    },
  };
  late HttpServer server;
  late GithubReleases sut;
  final answers = <String, _Answer>{};
  final asked = <HttpRequest>[];

  Future<HttpServer> listen(Future<HttpServer> opening) async {
    final server = await opening;
    server.listen((request) async {
      asked.add(request);
      await answers[request.uri.path]?.call(request);
      await request.response.close().onError<IOException>((_, _) {});
    }, onError: (_) {});
    addTearDown(() => server.close(force: true));
    return server;
  }

  GithubReleases newPage({required Duration patience}) => GithubReleases(
    page: Uri.parse('https://127.0.0.1:${server.port}/releases'),
    trust: SecurityContext()..setTrustedCertificatesBytes(utf8.encode(_certificate)),
    timeout: patience,
  );

  setUp(() async {
    answers.clear();
    asked.clear();
    final keys = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(_certificate))
      ..usePrivateKeyBytes(utf8.encode(_key));
    server = await listen(HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, keys));
    sut = newPage(patience: const Duration(seconds: 20));
  });

  _Answer say(Object? json) =>
      (request) => request.response.write(jsonEncode(json));
  _Answer refuse(int status) =>
      (request) => request.response.statusCode = status;
  _Answer lead(String address) =>
      (request) => request.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', address);

  Matcher isUnavailable(String because) =>
      throwsA(isA<ReleasesUnavailable>().having((error) => error.reason, 'reason', contains(because)));

  Future<int> load() => sut.open(release, 'allsorts-0.2.0.apk').fold(0, (length, chunk) => length + chunk.length);

  test('says which version is the newest, wherever the page leads for that', () async {
    answers[newest] = lead('https://localhost:${server.port}/files/newest.json');
    answers['/files/newest.json'] = say(described);

    final found = (await sut.findNewest())!;

    expect('${found.version}', '0.2.0');
    expect(found.news, 'Films start sooner.');
    expect(found.files['allsorts-0.2.0.apk']!.size, 3000);
  });

  test('says nothing about who is asking, and sends back no cookie', () async {
    answers[newest] = (request) {
      request.response.cookies.add(Cookie('visitor', '1')..path = '/');
      lead('/files/newest.json')(request);
    };
    answers['/files/newest.json'] = say(described);

    await sut.findNewest();
    await sut.findNewest();

    expect(asked, hasLength(4));
    for (final request in asked) {
      final headers = <String>[];
      request.headers.forEach((name, _) => headers.add(name));
      expect(headers, unorderedEquals(['user-agent', 'host', 'accept-encoding']));
      expect(request.headers.value('user-agent'), 'Allsorts');
      expect(request.uri.query, isEmpty);
    }
  });

  test('knows when nothing is out', () async {
    answers[newest] = refuse(HttpStatus.notFound);

    expect(await sut.findNewest(), isNull);
  });

  for (final (what, answer, because) in <(String, _Answer, String)>[
    ('is too busy', refuse(HttpStatus.tooManyRequests), '429'),
    ('leads nowhere', refuse(HttpStatus.found), '302'),
    ('leads to a way that is not encrypted', lead('http://127.0.0.1:1/newest.json'), 'not encrypted'),
    ('leads in a circle', lead(newest), 'leads from one address to the next'),
    ('says something else', (request) => request.response.write('<html>'), 'cannot be read'),
    ('says something unreadable', (request) => request.response.add([0xff, 0xfe]), 'cannot be read'),
    ('does not say a version', say({'news': 'Much'}), 'Nothing says which release'),
    ('says far too much', (request) => request.response.write(' ' * (1 << 20)), 'too long'),
  ]) {
    test('has no answer when the page $what', () async {
      answers[newest] = answer;

      await expectLater(sut.findNewest(), isUnavailable(because));
    });
  }

  test('never asks where the way is not encrypted', () async {
    final open = await listen(HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    answers[newest] = lead('http://127.0.0.1:${open.port}/open');

    await expectLater(sut.findNewest(), isUnavailable('not encrypted'));
    expect(asked, hasLength(1));
  });

  test('has no answer from somebody who only says that they are the page', () async {
    final sut = GithubReleases(page: Uri.parse('https://127.0.0.1:${server.port}/releases'));

    await expectLater(sut.findNewest(), isUnavailable('CERTIFICATE_VERIFY_FAILED'));
    expect(asked, isEmpty);
  });

  test('has no answer when nobody is there', () async {
    await server.close(force: true);

    await expectLater(sut.findNewest(), isUnavailable('refused'));
  });

  test('hands over the file of a version', () async {
    answers[file] = lead('https://localhost:${server.port}/files/1');
    answers['/files/1'] = (request) => request.response.add(List.filled(3000, 1));

    expect(await load(), 3000);
  });

  test('says so when the file breaks off', () async {
    answers[file] = (request) async {
      final socket = await (request.response..contentLength = 3000).detachSocket();
      socket.add(List.filled(1000, 1));
      await socket.flush();
      socket.destroy();
    };

    await expectLater(load(), isUnavailable('Connection closed'));
  });

  test('has no answer from a page that takes too long', () async {
    final end = Completer<void>();
    addTearDown(end.complete);
    answers[newest] = (_) => end.future;
    sut = newPage(patience: const Duration(milliseconds: 200));

    await expectLater(sut.findNewest(), isUnavailable('No answer within'));
  });

  test('says so when the file stops coming', () async {
    answers[file] = (request) async {
      final socket = await (request.response..contentLength = 3000).detachSocket();
      socket.add(List.filled(1000, 1));
      await socket.drain<void>();
    };
    sut = newPage(patience: const Duration(seconds: 1));

    await expectLater(load(), isUnavailable('No answer within'));
  });

  test('ends the line when nobody wants more of a file', () async {
    final ended = Completer<void>();
    answers[file] = (request) async {
      final socket = await (request.response..contentLength = 1 << 30).detachSocket();
      socket.done.ignore();
      socket.add(List.filled(1000, 1));
      await socket.drain<void>().onError<IOException>((_, _) {});
      ended.complete();
    };

    await sut.open(release, 'allsorts-0.2.0.apk').first;
    await ended.future;
  });
}

/// Good for 127.0.0.1 and localhost until 2126, and trusted by nobody but this test.
const _certificate = '''
-----BEGIN CERTIFICATE-----
MIIBezCCASCgAwIBAgIUKwmZS3tACvPTwHgLr/8lXIwxXiUwCgYIKoZIzj0EAwIw
FDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTI2MTIyNDEwNDIwMloYDzIxMjYxMTMw
MTA0MjAyWjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjO
PQMBBwNCAAQXNo/6n7T9GKc96WWYk+nwTTtHwIcauHRB8zfd+H/uA2Vm45l7DRWp
uyqi+7l4Uxskx4DvH6ig6MNmOEIyk1azo04wTDAdBgNVHQ4EFgQUWMp5jOc2LqS1
sFDofb67ZqkUHUEwGgYDVR0RBBMwEYIJbG9jYWxob3N0hwR/AAABMA8GA1UdEwEB
/wQFMAMBAf8wCgYIKoZIzj0EAwIDSQAwRgIhAOXur23Q3rc0wP8rT3PzHpGN0fut
8Xj6ur3hk9SUuFy5AiEApiUD8dYAcAhAwTXP49RlbWhcM1/k1J3A5eEjL8JIg74=
-----END CERTIFICATE-----
''';

const _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgqBTdjoj9WSc1jMlU
16Unx5feitobt4Pnnrf3zBUySQGhRANCAAQXNo/6n7T9GKc96WWYk+nwTTtHwIca
uHRB8zfd+H/uA2Vm45l7DRWpuyqi+7l4Uxskx4DvH6ig6MNmOEIyk1az
-----END PRIVATE KEY-----
''';
