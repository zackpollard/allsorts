import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

/// Made for this test and used nowhere else. Nobody vouches for it.
const _certificate = '''
-----BEGIN CERTIFICATE-----
MIIBXjCCAQSgAwIBAgIUVQDKgj/uzEkBkzKgY/E6cFMnnqMwCgYIKoZIzj0EAwIw
FDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTI2MTIyMjE3MzM0MloYDzIxMjYxMTI4
MTczMzQyWjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjO
PQMBBwNCAASWa2TihCfu3l1RTl8F+dQoEq9Kq9Up103wrHlVpDm6fL2ZiUXIu3Jb
hWBi/qpyKcJy7VWG08fZjRqj6cWz6agCozIwMDAdBgNVHQ4EFgQUqT5F814rmQq+
bUm13HoZf1BJ4ykwDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNIADBFAiEA
sA2g9Q/2wRh1pTjVFd/dSjdDqRlpxsCt5fWDQQA/wTwCIA6ulTQBfieFe5d3cyEk
Q/VTsLAejVAKBfPfPs8FC6w7
-----END CERTIFICATE-----
''';
const _key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg5insc0Thtc+KaN0N
25ApNrXdr8uSQDoIvbRKPhzWDLahRANCAASWa2TihCfu3l1RTl8F+dQoEq9Kq9Up
103wrHlVpDm6fL2ZiUXIu3JbhWBi/qpyKcJy7VWG08fZjRqj6cWz6agC
-----END PRIVATE KEY-----
''';

void main() {
  /// Takes its time to answer.
  Future<ApiResponse> ask(String path) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await request.response.close();
    });
    final sut = IoTransport(responseTimeout: const Duration(milliseconds: 50));
    addTearDown(sut.close);
    return sut.send(
      ApiRequest(method: 'POST', uri: Uri.parse('http://127.0.0.1:${server.port}$path'), headers: const {}),
    );
  }

  test('gives up on a server that does not answer', () async {
    await expectLater(ask('/Items/i1'), throwsA(isA<ServerUnreachable>()));
  });

  group('tells whether a question may have been heard', () {
    Future<Object?> fail(int port) async {
      final sut = IoTransport();
      addTearDown(sut.close);
      try {
        return await sut.send(ApiRequest(method: 'POST', uri: Uri.parse('http://127.0.0.1:$port/'), headers: const {}));
      } on ServerUnreachable catch (error) {
        return error.wasHeard;
      }
    }

    test('by a server that hung up on it', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((line) => line.listen((_) => line.destroy(), onError: (_) {}));

      expect(await fail(server.port), isTrue);
    });

    test('where nobody is', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();

      expect(await fail(port), isFalse);
    });
  });

  test('names nothing someone searched for when the line breaks', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((line) => line.listen((_) => line.destroy(), onError: (_) {}));
    final sut = IoTransport();
    addTearDown(sut.close);
    final uri = Uri.parse('http://127.0.0.1:${server.port}/Items?searchTerm=secret');

    final answer = sut.send(ApiRequest(method: 'GET', uri: uri, headers: const {}));

    await expectLater(
      answer,
      throwsA(isA<ServerUnreachable>().having((error) => error.reason, 'reason', isNot(contains('secret')))),
    );
  });

  for (final (year, isClockUnset) in [(1970, true), (2027, false)]) {
    test('says when it is the certificate that keeps it from a server, in $year', () async {
      final context = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(_certificate))
        ..usePrivateKeyBytes(utf8.encode(_key));
      final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context);
      addTearDown(() => server.close(force: true));
      server.listen((request) => request.response.close(), onError: (_) {});
      final sut = IoTransport(now: () => DateTime(year));
      addTearDown(sut.close);

      final answer = sut.send(
        ApiRequest(method: 'GET', uri: Uri.parse('https://127.0.0.1:${server.port}/'), headers: const {}),
      );

      await expectLater(
        answer,
        throwsA(isA<CertificateNotTrusted>().having((error) => error.isClockUnset, 'isClockUnset', isClockUnset)),
      );
    });
  }

  test('takes a server without encryption for one that does not answer', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response.close());
    final sut = IoTransport();
    addTearDown(sut.close);

    final answer = sut.send(
      ApiRequest(method: 'GET', uri: Uri.parse('https://127.0.0.1:${server.port}/'), headers: const {}),
    );

    await expectLater(answer, throwsA(allOf(isA<ServerUnreachable>(), isNot(isA<CertificateNotTrusted>()))));
  });

  test('waits for a channel that takes long to open, because the server keeps it open for us', () async {
    final answer = await ask('/Items/c1/PlaybackInfo');

    expect(answer.statusCode, 200);
  });

  for (final (body, type, sent) in <(Object, String, String)>[
    (const {'Name': 'Zoë'}, 'application/json; charset=utf-8', '{"Name":"Zoë"}'),
    (const PlainText('Zoë\n"one"'), 'text/plain; charset=utf-8', 'Zoë\n"one"'),
    (PlainText.ofPicture(const [255, 216, 0], type: 'image/jpeg'), 'image/jpeg', '/9gA'),
  ]) {
    test('sends ${body.runtimeType} as $type', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = server.first.then((request) async {
        final text = await utf8.decodeStream(request);
        unawaited(request.response.close());
        return ('${request.headers.contentType}', text);
      });
      final sut = IoTransport();
      addTearDown(sut.close);

      await sut.send(
        ApiRequest(method: 'POST', uri: Uri.parse('http://127.0.0.1:${server.port}/'), headers: const {}, body: body),
      );

      expect(await received, (type, sent));
    });
  }

  test('passes on cookies as they were written', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response.headers
        ..add('set-cookie', 'connect.sid=s%3Aab%2Bc.d%3D; Path=/; Expires=Thu, 21 Jan 2027 21:42:11 GMT; HttpOnly')
        ..add('set-cookie', '_csrf="a b",c')
        ..add('set-cookie', 'empty=; Secure')
        ..add('set-cookie', 'nonsense');
      unawaited(request.response.close());
    });
    final sut = IoTransport();
    addTearDown(sut.close);

    final answer = await sut.send(
      ApiRequest(method: 'GET', uri: Uri.parse('http://127.0.0.1:${server.port}/'), headers: const {}),
    );

    expect(answer.cookies, {'connect.sid': 's%3Aab%2Bc.d%3D', '_csrf': '"a b",c', 'empty': ''});
  });

  test('says what came, also when it is nothing it reads', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..headers.set('content-type', request.uri.path == '/page' ? 'text/html; charset=utf-8' : 'image/jpg')
        ..write('any');
      unawaited(request.response.close());
    });
    final sut = IoTransport();
    addTearDown(sut.close);

    for (final (path, mimeType) in [('page', 'text/html'), ('picture', 'image/jpg')]) {
      final answer = await sut.send(
        ApiRequest(method: 'GET', uri: Uri.parse('http://127.0.0.1:${server.port}/$path'), headers: const {}),
      );

      expect((answer.body, answer.mimeType), (null, mimeType));
    }
  });

  test('passes on what time it is on the server', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final date = DateTime.utc(2026, 12, 22, 20, 15);
    server.listen((request) {
      request.response.headers.date = date;
      unawaited(request.response.close());
    });
    final dates = <DateTime>[];
    final sut = IoTransport(onDate: dates.add);
    addTearDown(sut.close);

    await sut.send(ApiRequest(method: 'GET', uri: Uri.parse('http://127.0.0.1:${server.port}/'), headers: const {}));

    expect(dates, [date]);
  });
}
