import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/shared/http_file_reader.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

void main() {
  final file = Uint8List.fromList([for (var i = 0; i < 1000; i++) i % 256]);
  late HttpServer server;
  late void Function(HttpRequest request) answer;
  final sut = HttpFileReader(timeout: const Duration(milliseconds: 300));

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => answer(request));
  });
  tearDown(() => server.close(force: true));

  Future<FilePart> read({int start = 100, int end = 110, int wholeLimit = wholeFileLimit}) => sut.read(
    Uri.parse('http://127.0.0.1:${server.port}/file'),
    authorization: 'me',
    start: start,
    end: end,
    wholeLimit: wholeLimit,
  );

  test('asks for a part, and says who is asking', () async {
    late HttpHeaders headers;
    answer = (request) {
      headers = request.headers;
      request.response
        ..statusCode = HttpStatus.partialContent
        ..headers.set('content-range', 'bytes 100-109/1000')
        ..add(file.sublist(100, 110))
        ..close();
    };

    final part = await read();

    expect((part.start, part.total), (100, 1000));
    expect(part.bytes, file.sublist(100, 110));
    expect(headers.value('range'), 'bytes=100-109');
    expect(headers.value('authorization'), 'me');
    expect(headers.value('accept-encoding'), 'identity');
  });

  for (final (name, length) in [('says how long it is', file.length), ('does not say how long it is', -1)]) {
    test('takes the whole file from a server that does not do parts and $name', () async {
      answer = (request) => request.response
        ..contentLength = length
        ..add(file.sublist(0, 300))
        ..add(file.sublist(300))
        ..close();

      final part = await read();

      expect((part.start, part.total), (0, 1000));
      expect(part.bytes, file);
    });
  }

  test('knows an empty file by its first byte missing', () async {
    answer = (request) => request.response
      ..statusCode = HttpStatus.requestedRangeNotSatisfiable
      ..close();

    expect((await read(start: 0)).total, 0);
    await expectLater(read(), throwsA(isA<RequestRejected>()));
  });

  test('refuses a whole file that does not fit into a TV', () async {
    answer = (request) => request.response
      ..contentLength = wholeFileLimit + 1
      ..add(file)
      ..flush();

    await expectLater(read(), throwsA(isA<FileTooLarge>()));
  });

  for (final (name, length) in [('says how long it is', file.length), ('does not say how long it is', -1)]) {
    test('refuses a whole file beyond a limit of its own from a server that $name', () async {
      answer = (request) => request.response
        ..contentLength = length
        ..add(file)
        ..close();

      await expectLater(read(wholeLimit: file.length - 1), throwsA(isA<FileTooLarge>()));
      expect((await read(wholeLimit: file.length)).bytes, file);
    });
  }

  test('says what the server refuses', () async {
    answer = (request) => request.response
      ..statusCode = 403
      ..close();

    await expectLater(read(), throwsA(isA<RequestRejected>().having((error) => error.statusCode, 'status', 403)));
  });

  for (final status in [502, 503, 504]) {
    test('takes the answer $status for a server that is not there yet', () async {
      answer = (request) => request.response
        ..statusCode = status
        ..close();

      await expectLater(read(), throwsA(isA<ServerUnreachable>()));
    });
  }

  test('does not leave a question open that it no longer waits for', () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    final hasHungUp = silent.first.then((connection) => connection.drain<void>());

    await expectLater(
      sut.read(Uri.parse('http://127.0.0.1:${silent.port}/file'), authorization: 'me', start: 0, end: 1),
      throwsA(isA<ServerUnreachable>()),
    );

    await hasHungUp.timeout(const Duration(seconds: 2));
  });

  for (final (name, misbehave) in <(String, void Function(HttpRequest))>[
    ('never answers', (request) {}),
    (
      'stops in the middle',
      (request) => request.response
        ..statusCode = HttpStatus.partialContent
        ..contentLength = 10
        ..headers.set('content-range', 'bytes 100-109/1000')
        ..add([1, 2])
        ..flush(),
    ),
    (
      'hangs up',
      (request) => unawaited(request.response.detachSocket(writeHeaders: false).then((socket) => socket.destroy())),
    ),
    (
      'does not say which part it sends',
      (request) => request.response
        ..statusCode = HttpStatus.partialContent
        ..add([1, 2])
        ..close(),
    ),
  ]) {
    test('gives up on a server that $name', () async {
      answer = misbehave;

      await expectLater(read(), throwsA(isA<ServerUnreachable>()));
    });
  }
}
