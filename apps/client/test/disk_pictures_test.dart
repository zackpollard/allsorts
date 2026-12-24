import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:client/constants.dart';
import 'package:client/platform/shared/disk_pictures.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/io.dart';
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

  /// The one that answers come over too.
  late HttpClient http;
  late IoTransport answers;

  /// Writing goes on after the picture is there.
  Future<void> settle() => Future.wait([for (final sut in suts) sut.rest]);

  setUp(() async {
    suts = [];
    http = HttpClient();
    answers = IoTransport(client: http);
    folder = Directory.systemTemp.createTempSync('pictures');
    now = DateTime(2026, 12, 22);
    requests = [];
    hosts = [];
    isReady = Completer()..complete();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/answer') {
        return request.response.close();
      }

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
    answers.close();
    await server.close(force: true);
    folder.deleteSync(recursive: true);
  });

  DiskPictures newSut({
    int limit = 10000,
    DateTime Function()? at,
    KnownAddresses? addresses,
    Duration patience = pictureLimit,
  }) {
    final sut = DiskPictures(
      folder,
      http: http,
      now: at ?? () => now,
      addressesOf: (_) => addresses,
      limit: limit,
      tidyDelay: Duration.zero,
      patience: patience,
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

  group('gives up on a line that has died', () {
    const patience = Duration(milliseconds: 400);
    late ServerSocket others;
    late Completer<void> isHungUp;
    setUp(() async {
      isHungUp = Completer();
      others = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    });
    tearDown(() => others.close());

    Future<Uint8List> loadFrom(void Function(Socket line) answer) {
      others.listen((line) {
        line.done.ignore();
        line.listen((_) => answer(line), onDone: isHungUp.complete);
      });
      return newSut(patience: patience).load(Uri.parse('http://127.0.0.1:${others.port}/a'), serverId: 's');
    }

    for (final (name, answer) in [
      ('before anything came', ''),
      ('in the middle of one', 'HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nshort'),
    ]) {
      test(name, () async {
        await expectLater(loadFrom((line) => line.write(answer)), throwsA(isA<ServerUnreachable>()));

        await isHungUp.future.timeout(const Duration(seconds: 5));
      });
    }

    test('but not on one that is slow', () async {
      final picture = loadFrom((line) async {
        line.write('HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\n');
        for (var i = 0; i < 5; i++) {
          await Future<void>.delayed(patience ~/ 4);
          line.write('$i');
        }
      });

      expect(await picture, hasLength(5));
    });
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

  test('has nothing left of a picture that was handed out', () async {
    final sut = newSut();
    for (final path in ['a', 'b']) {
      await sut.load(at(path), serverId: 's');
    }

    expect(await (sut.rest as Future<Object?>), isNull);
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

  group('beside answers', () {
    Future<ApiResponse> ask(Uri uri) =>
        answers.send(ApiRequest(method: 'GET', uri: uri, headers: const {'Authorization': 'Token="secret"'}));

    test('hold none of them up, however many are on their way', () async {
      isReady = Completer();
      final sut = newSut();
      final pictures = [for (var i = 0; i < 50; i++) sut.load(at('$i'), serverId: 's')];

      expect((await ask(at('answer')).timeout(const Duration(seconds: 5))).statusCode, 200);

      isReady.complete();
      expect(await Future.wait(pictures), hasLength(50));
    });

    test('come over the same line, which stays good after one that went wrong', () async {
      final lines = <int>{};
      final others = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => others.close(force: true));
      final asked = <String, String?>{};
      others.listen((request) async {
        lines.add(request.connectionInfo!.remotePort);
        asked[request.uri.path] = request.headers.value('Authorization');
        request.response.statusCode = request.uri.path == '/gone' ? HttpStatus.notFound : HttpStatus.ok;
        request.response.add(List.filled(100, 1));
        await request.response.close();
      });
      final there = Uri.parse('http://127.0.0.1:${others.port}');
      final sut = newSut();

      await ask(there.replace(path: 'answer'));
      await sut.load(there.replace(path: 'a'), serverId: 's');
      await expectLater(
        sut.load(there.replace(path: 'gone'), serverId: 's'),
        throwsA(isA<NetworkImageLoadException>()),
      );
      await ask(there.replace(path: 'answer'));

      expect(lines, hasLength(1));
      expect(asked, {'/answer': 'Token="secret"', '/a': null, '/gone': null}, reason: 'who asks is for answers only');
    });

    test('leave the way open for the next answer when one breaks off', () async {
      final others = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(others.close);
      var lines = 0;
      others.listen((socket) {
        final isFirst = ++lines == 1;
        socket.listen((_) {
          socket.write('HTTP/1.1 200 OK\r\nContent-Length: ${isFirst ? 100 : 5}\r\n\r\nshort');
          if (isFirst) {
            socket.destroy();
          }
        });
      });
      final there = Uri.parse('http://127.0.0.1:${others.port}');

      await expectLater(newSut().load(there.replace(path: 'a'), serverId: 's'), throwsA(isA<ServerUnreachable>()));

      expect((await ask(there.replace(path: 'b'))).statusCode, 200);
    });

    test('try the other address when nobody takes the line at the first', () async {
      final silent = at('', host: 'localhost').replace(path: '');
      final here = at('').replace(path: '');
      final alone = newSut();
      // Only the silent one is up against the clock. A busy computer can need as long to open a line to itself.
      await alone.load(here.replace(path: 'before'), serverId: 's');
      hosts.clear();
      http
        ..connectionTimeout = const Duration(milliseconds: 50)
        ..connectionFactory = (uri, _, _) async => uri.host == 'localhost'
            ? ConnectionTask.fromSocket(Completer<Socket>().future, () {})
            : throw StateError('There is a line already');
      var isSilent = false;
      final sut = newSut(
        addresses: KnownAddresses([
          silent,
          here,
        ], check: (address) async => address == silent && isSilent ? const ServerUnreachable('') : null),
      );

      await expectLater(alone.load(silent.replace(path: 'a'), serverId: 's'), throwsA(isA<ServerUnreachable>()));
      final picture = sut.load(silent.replace(path: 'b'), serverId: 's');
      isSilent = true;

      expect(await picture, hasLength(100));
      expect(hosts, ['127.0.0.1']);
    });
  });
}
