import 'dart:async';
import 'dart:io';

import 'package:jellyfin_api/io.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

void main() {
  test('hangs up on a line that opens after nobody waits for it any more', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final gaveUp = Completer<void>();
    final hungUp = Completer<void>();
    server.listen((request) async {
      await gaveUp.future;
      final socket = await WebSocketTransformer.upgrade(request);
      await socket.drain<void>();
      hungUp.complete();
    });
    const sut = IoSocketConnector(timeout: Duration(milliseconds: 50));

    await expectLater(
      sut.connect(Uri.parse('http://127.0.0.1:${server.port}/socket'), const {}),
      throwsA(isA<ServerUnreachable>()),
    );
    gaveUp.complete();

    await hungUp.future.timeout(const Duration(seconds: 5));
  });
}
