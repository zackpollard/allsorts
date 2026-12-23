import 'dart:async';
import 'dart:io';

import 'package:client/platform/shared/disk_pictures.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

void main() {
  late Directory folder;
  late HttpServer server;
  late List<Uri> requests;
  late List<String?> hosts;

  /// Holds back every answer until it completes.
  late Completer<void> isReady;
  late DateTime now;
  late List<DiskPictures> suts;

  /// Writing goes on after the picture is there.
  Future<void> settle() => Future.wait([for (final sut in suts) sut.rest]);

  setUp(() async {
    suts = [];
    folder = Directory.systemTemp.createTempSync('pictures');
    now = DateTime(2026, 12, 22);
    requests = [];
    hosts = [];
    isReady = Completer()..complete();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add(request.uri);
      hosts.add(request.headers.host);
      await isReady.future;
      request.response.statusCode = request.uri.path == '/none' ? HttpStatus.notFound : HttpStatus.ok;
      request.response.add(List.filled(100, request.uri.path.length));
      await request.response.close();
    });
  });
  tearDown(() async {
    await settle();
    await server.close(force: true);
    folder.deleteSync(recursive: true);
  });

  DiskPictures newSut({int limit = 10000, DateTime Function()? at, KnownAddresses? addresses}) {
    final sut = DiskPictures(
      folder,
      now: at ?? () => now,
      addressesOf: (_) => addresses,
      limit: limit,
      tidyDelay: Duration.zero,
    );
    suts.add(sut);
    return sut;
  }

  Uri at(String path, {String host = '127.0.0.1'}) => Uri.parse('http://$host:${server.port}/$path');
  List<File> files() => [...folder.listSync(recursive: true).whereType<File>()];

  test('asks the server only once, also at the next start and at another address', () async {
    final first = await newSut().load(at('a?tag=1'), serverId: 's');
    await settle();

    final again = await newSut().load(at('a?tag=1', host: 'localhost'), serverId: 's');
    await newSut().load(at('a?tag=2'), serverId: 's');

    expect(again, first);
    expect(requests.map((uri) => '$uri'), ['/a?tag=1', '/a?tag=2']);
  });

  test('asks where the server is by now', () async {
    final here = Uri.parse('http://127.0.0.1:${server.port}');
    final gone = Uri.parse('http://10.0.0.2:8096');
    final sut = newSut(
      addresses: KnownAddresses([
        gone,
        here,
      ], check: (address) async => address == here ? null : const ServerUnreachable('')),
    );

    expect(await sut.load(gone.replace(path: 'abc'), serverId: 's'), hasLength(100));
    expect(await sut.load(gone.replace(path: 'large'), serverId: 's', isKept: false), hasLength(100));
    expect(requests.map((uri) => '$uri'), ['/abc', '/large']);
  });

  test('keeps nothing of what is only looked at once', () async {
    final sut = newSut();

    await sut.load(at('a'), serverId: 's', isKept: false);
    await settle();

    expect(files(), isEmpty);
  });

  test('asks for one that is not of the server where it is, also below an address of the server', () async {
    final sut = newSut(
      addresses: KnownAddresses(
        [at('', host: 'localhost'), at('')].map((uri) => uri.replace(path: '')),
        check: (_) async => null,
      ),
    );

    await sut.load(at('requests/a'), serverId: 's', isOutside: true);
    await sut.load(at('b'), serverId: 's');

    expect(hosts, ['127.0.0.1', 'localhost']);
  });

  test('says what went wrong, and keeps nothing of it', () async {
    final sut = newSut();
    final gone = at('b');

    await expectLater(
      sut.load(at('none'), serverId: 's'),
      throwsA(isA<NetworkImageLoadException>().having((error) => error.statusCode, 'statusCode', 404)),
    );
    await server.close(force: true);
    await expectLater(sut.load(gone, serverId: 's'), throwsA(isA<ServerUnreachable>()));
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

  test('keeps nothing of a server that was removed while its pictures were on their way', () async {
    final sut = newSut();
    await sut.load(at('a'), serverId: 's');
    await settle();
    isReady = Completer();
    final late = [
      for (final serverId in ['s', 'new', 'other']) sut.load(at('b'), serverId: serverId),
    ];
    while (requests.length < 4) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    await sut.removeServer('s');
    await sut.removeServer('new');
    isReady.complete();
    expect(await Future.wait(late), everyElement(hasLength(100)));
    await settle();
    expect(folder.listSync(), hasLength(1));

    // Someone signed in there again.
    await sut.load(at('b'), serverId: 's');
    await settle();
    expect(folder.listSync(), hasLength(2));
  });

  test('keeps nothing that was being written while its server was removed', () async {
    late final DiskPictures sut;
    late final Future<void> removed;
    DateTime removeMeanwhile() {
      final file = files().single;
      removed = sut.removeServer('s');
      sleep(const Duration(milliseconds: 200));
      // As when the system makes the file a moment later.
      file.createSync(recursive: true);
      return now;
    }

    sut = newSut(at: removeMeanwhile);

    await sut.load(at('a'), serverId: 's');
    await settle();
    await removed;

    expect(folder.listSync(), isEmpty);
  });
}
