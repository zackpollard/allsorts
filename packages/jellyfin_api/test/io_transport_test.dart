import 'dart:async';
import 'dart:io';

import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  /// Takes its time to answer.
  Future<ApiResponse> ask(String path) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await request.response.close();
    });
    final sut = IoTransport(
      responseTimeout: const Duration(milliseconds: 50),
      openingTimeout: const Duration(seconds: 5),
    );
    addTearDown(sut.close);
    return sut.send(
      ApiRequest(method: 'POST', uri: Uri.parse('http://127.0.0.1:${server.port}$path'), headers: const {}),
    );
  }

  test('gives up on a server that does not answer', () async {
    await expectLater(ask('/Items/i1'), throwsA(isA<ServerUnreachable>()));
  });

  test('waits for a channel that takes long to open, because the server keeps it open for us', () async {
    final answer = await ask('/Items/c1/PlaybackInfo');

    expect(answer.statusCode, 200);
  });
}
