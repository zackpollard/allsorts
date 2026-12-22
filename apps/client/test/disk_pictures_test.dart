import 'dart:io';

import 'package:client/platform/shared/disk_pictures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory folder;
  late HttpServer server;
  late List<Uri> requests;
  late DateTime now;
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('pictures');
    now = DateTime(2026, 12, 22);
    requests = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      requests.add(request.uri);
      request.response.statusCode = request.uri.path == '/none' ? HttpStatus.notFound : HttpStatus.ok;
      request.response.add(List.filled(100, request.uri.path.length));
      request.response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    folder.deleteSync(recursive: true);
  });

  DiskPictures newSut({int limit = 10000}) =>
      DiskPictures(folder, now: () => now, limit: limit, tidyDelay: Duration.zero);
  Uri at(String path, {String host = '127.0.0.1'}) => Uri.parse('http://$host:${server.port}/$path');
  List<File> files() => [...folder.listSync(recursive: true).whereType<File>()];

  /// Writing goes on after the picture is there.
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 300));

  test('asks the server only once, also at the next start and at another address', () async {
    final first = await newSut().load(at('a?tag=1'), serverId: 's');
    await settle();

    final again = await newSut().load(at('a?tag=1', host: 'localhost'), serverId: 's');
    await newSut().load(at('a?tag=2'), serverId: 's');

    expect(again, first);
    expect(requests.map((uri) => '$uri'), ['/a?tag=1', '/a?tag=2']);
  });

  test('says what went wrong, and keeps nothing of it', () async {
    final sut = newSut();
    final gone = at('b');

    await expectLater(
      sut.load(at('none'), serverId: 's'),
      throwsA(isA<NetworkImageLoadException>().having((error) => error.statusCode, 'statusCode', 404)),
    );
    await server.close(force: true);
    await expectLater(sut.load(gone, serverId: 's'), throwsA(isA<IOException>()));
    await settle();

    expect(files(), isEmpty);
  });

  test('goes past a file that was cut off when the power went', () async {
    final sut = newSut();
    await sut.load(at('a'), serverId: 's');
    await settle();
    files().single.writeAsBytesSync(const []);

    expect(await sut.load(at('a'), serverId: 's'), hasLength(100));
    expect(requests, hasLength(2));
  });

  test('makes room by what was looked at longest ago', () async {
    final sut = newSut(limit: 1000);
    for (var i = 0; i < 9; i++) {
      await sut.load(at('$i'), serverId: 's');
      await settle();
      now = now.add(const Duration(days: 2));
    }
    await sut.load(at('0'), serverId: 's');
    await settle();
    now = now.add(const Duration(days: 2));

    await sut.load(at('9'), serverId: 's');
    await settle();
    expect(files(), hasLength(9));

    requests.clear();
    for (final path in ['0', '2', '9', '1']) {
      await sut.load(at(path), serverId: 's');
    }
    expect(requests.map((uri) => uri.path), ['/1']);
  });

  test('forgets one picture, and those of one server', () async {
    final sut = newSut();
    await sut.load(at('a'), serverId: 's');
    await sut.load(at('b'), serverId: 's');
    await sut.load(at('a'), serverId: '../other');
    await settle();
    expect(folder.listSync(), hasLength(2));

    expect(await sut.drop(at('a'), serverId: 's'), isTrue);
    expect(await sut.drop(at('a'), serverId: 's'), isFalse);
    expect(files(), hasLength(2));

    await sut.removeServer('s');
    await sut.removeServer('unknown');
    expect(files(), hasLength(1));
  });
}
