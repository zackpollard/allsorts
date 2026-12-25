import 'dart:io';
import 'dart:typed_data';

import 'package:client/platform/shared/http_file_source.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

void main() {
  final file = Uint8List.fromList([for (var i = 0; i < 1000; i++) i % 256]);
  late HttpServer server;
  late void Function(HttpRequest request) answer;
  final sut = HttpFileSource();

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => answer(request));
  });
  tearDown(() => server.close(force: true));

  Uri at(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  Future<Uint8List> read(FileAnswer answer) async =>
      Uint8List.fromList([await for (final block in answer.bytes) ...block]);

  test('asks for all of a file, and says who is asking', () async {
    late HttpHeaders headers;
    answer = (request) {
      headers = request.headers;
      request.response
        ..contentLength = file.length
        ..add(file)
        ..close();
    };
    final got = await sut.open(at('/film'), authorization: 'me', start: 0);
    expect((got.statusCode, got.start, got.total), (200, 0, 1000));
    expect(await read(got), file);
    expect((headers.value('authorization'), headers.value('range')), ('me', null));
    expect(headers.value('accept-encoding'), 'identity');
  });

  for (final (total, expected) in [('1000', 1000), ('*', null)]) {
    test('goes on from a byte where the whole has $total', () async {
      answer = (request) {
        expect(request.headers.value('range'), 'bytes=400-');
        request.response
          ..statusCode = HttpStatus.partialContent
          ..headers.set('content-range', 'bytes 400-999/$total')
          ..add(file.sublist(400))
          ..close();
      };
      final got = await sut.open(at('/film'), authorization: 'me', start: 400);
      expect((got.statusCode, got.start, got.total), (206, 400, expected));
      expect(await read(got), file.sublist(400));
    });
  }

  test('knows no length that the server does not say', () async {
    answer = (request) => request.response
      ..add(file)
      ..close();
    final got = await sut.open(at('/film'), authorization: 'me', start: 0);
    expect(got.total, isNull);
    expect(await read(got), file);
  });

  test('has nothing of what is refused', () async {
    answer = (request) => request.response
      ..statusCode = HttpStatus.forbidden
      ..write('no')
      ..close();
    final got = await sut.open(at('/film'), authorization: 'me', start: 0);
    expect(got.statusCode, 403);
    expect(await read(got), isEmpty);
  });

  test('says that the server is away when the line breaks in the middle', () async {
    answer = (request) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.add([...'HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n'.codeUnits, ...file.sublist(0, 300)]);
      await socket.flush();
      socket.destroy();
    };
    final got = await sut.open(at('/film'), authorization: 'me', start: 0);
    await expectLater(read(got), throwsA(isA<ServerUnreachable>()));
  });

  test('says so too when nobody is there', () async {
    final gone = at('/film');
    await server.close(force: true);
    await expectLater(sut.open(gone, authorization: 'me', start: 0), throwsA(isA<ServerUnreachable>()));
    await expectLater(sut.tell('DELETE', gone, authorization: 'me'), throwsA(isA<ServerUnreachable>()));
  });

  test('tells the server something', () async {
    final heard = <String>[];
    answer = (request) {
      heard.add('${request.method} ${request.uri} ${request.headers.value('authorization')}');
      request.response
        ..statusCode = HttpStatus.noContent
        ..close();
    };
    await sut.tell('DELETE', at('/Videos?a=b'), authorization: 'me');
    expect(heard, ['DELETE /Videos?a=b me']);
  });
}
