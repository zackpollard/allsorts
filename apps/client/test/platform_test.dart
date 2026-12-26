import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/constants.dart';
import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/shared/closed_files.dart';
import 'package:client/platform/shared/file_store.dart';
import 'package:client/platform/shared/lan_discovery.dart';
import 'package:client/platform/shared/playlist_relay.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// A socket without a network fails like this: not when it is told to send, but a moment later, and for good.
class _DatagramSocket extends Stream<RawSocketEvent> implements RawDatagramSocket {
  _DatagramSocket({required this.answer});

  /// Null when there is no network.
  final String? answer;
  final _events = StreamController<RawSocketEvent>();
  bool isOpen = true;

  @override
  int send(List<int> buffer, InternetAddress address, int port) {
    if (answer == null) {
      _events.addError(const SocketException('Send failed'));
      close();
      return 0;
    }

    _events.add(RawSocketEvent.read);
    return buffer.length;
  }

  @override
  Datagram? receive() => Datagram(utf8.encode(answer!), InternetAddress('10.0.0.2'), 7359);

  @override
  void close() {
    isOpen = false;
    unawaited(_events.close());
  }

  @override
  StreamSubscription<RawSocketEvent> listen(
    void Function(RawSocketEvent event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _events.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('FileStore', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('store'));
    tearDown(() => folder.deleteSync(recursive: true));

    test('keeps the last of several quick writes', () async {
      final sut = await FileStore.open(folder);
      await Future.wait([sut.write('a', '1'), sut.write('a', '2'), sut.write('b', '3'), sut.write('b', null)]);

      final reopened = await FileStore.open(folder);

      expect(reopened.read('a'), '2');
      expect(reopened.read('b'), isNull);
    });

    test('forgets everything that begins alike', () async {
      final sut = await FileStore.open(folder);
      await Future.wait([sut.write('a/1', '1'), sut.write('a/2', '2'), sut.write('ab', '3'), sut.removeAll('a/')]);

      final reopened = await FileStore.open(folder);

      expect([reopened.read('a/1'), reopened.read('a/2'), reopened.read('ab')], [null, null, '3']);
    });

    test('is closed to other people, also when it was open to them before', () async {
      String modeOf(FileSystemEntity entity) => entity.statSync().modeString();
      final file = File('${folder.path}/settings.json')..writeAsStringSync('{"a": "1"}');
      expect(modeOf(file), isNot('rw-------'));

      final sut = await FileStore.open(folder, protect: closeToOthers);
      expect((modeOf(folder), modeOf(file)), ('rwx------', 'rw-------'));
      await sut.write('a', '2');

      expect(modeOf(file), 'rw-------');
      expect((await FileStore.open(folder, protect: closeToOthers)).read('a'), '2');
    }, skip: Platform.isWindows);

    test('is written in a way that only the device understands', () async {
      final sut = await FileStore.open(folder, writing: utf8.fuse(gzip));
      await sut.write('token', 'secret');

      final written = File('${folder.path}/settings.json').readAsBytesSync();
      expect(utf8.decode(gzip.decode(written)), '{"token":"secret"}');
      expect((await FileStore.open(folder, writing: utf8.fuse(gzip))).read('token'), 'secret');
    });

    test('says when all is on the disk, also after something could not be kept', () async {
      final sut = await FileStore.open(folder);
      final inTheWay = Directory('${folder.path}/settings.json.new')..createSync();
      final failure = expectLater(sut.write('a', '1'), throwsA(isA<FileSystemException>()));
      await sut.flush();
      await failure;
      inTheWay.deleteSync();

      unawaited(sut.write('b', '2'));
      await sut.flush();

      final reopened = await FileStore.open(folder);
      expect([reopened.read('a'), reopened.read('b')], ['1', '2']);
    });

    test('starts empty when the file is damaged, and hands that over first', () async {
      final file = File('${folder.path}/settings.json')..writeAsStringSync('{"a": ');
      expect((await FileStore.open(folder)).read('a'), isNull);

      final found = <String>[];
      final sut = await FileStore.open(folder, onUnreadable: (file, _) => found.add(file.readAsStringSync()));

      expect(sut.read('a'), isNull);
      expect(found, ['{"a": ']);
      file.deleteSync();
      await FileStore.open(folder, onUnreadable: (file, _) => fail('There was none yet'));
    });
  });

  group('LoopbackRelay', () {
    late HttpServer server;
    late Uri address;
    final agents = <String?>{};
    setUp(() async {
      agents.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      address = Uri.http('${server.address.address}:${server.port}', '/live.m3u8');
      server.listen((request) {
        agents.add(request.headers.value(HttpHeaders.userAgentHeader));
        request.response
          ..statusCode = request.uri.path == address.path ? HttpStatus.ok : HttpStatus.notFound
          ..write('#EXTM3U');
        request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    Future<HttpClientResponse> get(Uri uri) async => (await HttpClient().getUrl(uri)).close();

    test('reads lists of the server', () async {
      final sut = LoopbackRelay();

      expect(await sut.read(address), '#EXTM3U');
      await expectLater(sut.read(address.resolve('/other')), throwsA(isA<StreamRefused>()));
      await server.close(force: true);
      await expectLater(sut.read(address), throwsA(allOf(isA<PlayerException>(), isNot(isA<StreamRefused>()))));
    });

    test('asks under the name of the player, for which the server converts the video already', () async {
      await LoopbackRelay().read(address);

      expect(agents, {videoAgent});
    });

    test('reads the rest of a list where the server hands out parts', () async {
      await server.close(force: true);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        final from = int.parse(
          RegExp(r'bytes=(\d+)-').firstMatch(request.headers.value(HttpHeaders.rangeHeader)!)![1]!,
        );
        final isPart = request.uri.path == '/x.m3u8' && from < 9;
        request.response
          ..statusCode = isPart ? HttpStatus.partialContent : HttpStatus.ok
          ..write('123456789'.substring(isPart ? from : 0));
        request.response.close();
      });
      final base = Uri.http('${server.address.address}:${server.port}');
      final sut = LoopbackRelay();

      expect(await sut.readFrom(base.resolve('/x.m3u8'), 6), '789');
      expect(await sut.readFrom(base.resolve('/x.m3u8'), 9), isNull);
      expect(await sut.readFrom(base.resolve('/whole.m3u8'), 6), isNull);
    });

    test('learns the size of a piece from its first byte', () async {
      final pieces = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => pieces.close(force: true));
      final ranges = <String?>[];
      pieces.listen((request) {
        ranges.add(request.headers.value(HttpHeaders.rangeHeader));
        final response = request.response;
        if (request.uri.path == '/whole.ts') {
          // A server that does not do parts sends all of it, and this one never comes to its end.
          response.add(List.filled(1000, 0));
          unawaited(response.flush());
          return;
        }

        if (request.uri.path == '/part.ts') {
          response
            ..statusCode = HttpStatus.partialContent
            ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-0/2120264')
            ..add([71]);
        } else {
          response.statusCode = HttpStatus.notFound;
        }
        unawaited(response.close());
      });
      final base = Uri.http('${pieces.address.address}:${pieces.port}');
      final sut = LoopbackRelay();

      expect(await sut.getSize(base.resolve('/part.ts')), 2120264);
      expect(await sut.getSize(base.resolve('/whole.ts')), isNull);
      expect(await sut.getSize(base.resolve('/gone.ts')), isNull);
      expect(ranges.toSet(), {'bytes=0-0'});
      await pieces.close(force: true);
      await expectLater(sut.getSize(base.resolve('/part.ts')), throwsA(isA<PlayerException>()));
    });

    group('a piece that is fetched beforehand', () {
      late HttpServer pieces;
      late Uri piece;
      late Future<void> Function(HttpResponse response) answer;
      var asked = 0;
      setUp(() async {
        asked = 0;
        pieces = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        piece = Uri.http('${pieces.address.address}:${pieces.port}', '/hls1/main/21.ts');
        pieces.listen((request) async {
          asked++;
          request.response.headers.contentType = ContentType('video', 'mp2t');
          await answer(request.response).onError<IOException>((_, _) {});
        });
      });
      tearDown(() => pieces.close(force: true));

      Future<void> send(HttpResponse response) async {
        response
          ..contentLength = 6
          ..write('123456');
        await response.close();
      }

      test('is handed out as often as somebody asks, and fetched once', () async {
        answer = send;
        final sut = await LoopbackRelay().fetch(piece);
        await sut.whole;

        final response = await get(sut.address);
        expect((response.headers.contentType?.subType, response.contentLength), ('mp2t', 6));
        expect(await utf8.decodeStream(response), '123456');
        expect(await utf8.decodeStream(await get(sut.address)), '123456');
        expect((sut.address.host, sut.address.path.split('.').last, sut.received, asked), ('127.0.0.1', 'ts', 6, 1));
      });

      test('comes on while the rest of it is still on its way', () async {
        final rest = Completer<void>();
        answer = (response) async {
          response
            ..bufferOutput = false
            ..contentLength = 6
            ..write('123');
          await response.flush();
          await rest.future;
          response.write('456');
          await response.close();
        };
        final sut = await LoopbackRelay().fetch(piece);
        final read = <String>[];
        final done = Completer<void>();
        (await get(sut.address)).transform(utf8.decoder).listen((text) {
          read.add(text);
          rest.isCompleted ? null : rest.complete();
        }, onDone: done.complete);
        await done.future;

        expect(read, ['123', '456']);
      });

      test('comes from the server again once it was dropped, also for somebody who reads it by then', () async {
        final rest = Completer<void>();
        answer = (response) async {
          response
            ..bufferOutput = false
            ..contentLength = 6
            ..write('123');
          await response.flush();
          await rest.future;
          response.write('456');
          await response.close();
        };
        final relay = LoopbackRelay();
        final sut = await relay.fetch(piece);
        final reading = (await get(sut.address)).transform(utf8.decoder).join();

        sut.drop();
        rest.complete();

        expect(await reading, '123456');
        expect(await utf8.decodeStream(await get(sut.address)), '123456');
        expect(asked, 2);
        await relay.offer(() async => 'a list without it');
        expect((await get(sut.address)).statusCode, HttpStatus.notFound);
      });

      test('that broke off is fetched once more, and never taken for a whole one', () async {
        answer = (response) async {
          final socket = await response.detachSocket(writeHeaders: false);
          socket.write('HTTP/1.1 200 OK\r\ncontent-length: 6\r\n\r\n123');
          await socket.flush();
          socket.destroy();
        };
        final sut = await LoopbackRelay().fetch(piece);
        await expectLater(sut.whole, throwsA(isA<PlayerException>()));

        await expectLater(get(sut.address).then(utf8.decodeStream), throwsA(isA<HttpException>()));
        answer = send;
        expect(await utf8.decodeStream(await get(sut.address)), '123456');
      });

      test('is not waited for by a player that closes, but goes on for the next one', () async {
        final rest = Completer<void>();
        answer = (response) async {
          response
            ..bufferOutput = false
            ..contentLength = 6
            ..write('123');
          await response.flush();
          await rest.future;
          response.write('456');
          await response.close();
        };
        final relay = LoopbackRelay();
        final sut = await relay.fetch(piece);
        final reading = utf8.decodeStream(await get(sut.address));

        relay.hangUp();

        await expectLater(reading.timeout(const Duration(seconds: 5)), throwsA(isA<HttpException>()));
        expect((await get(sut.address)).statusCode, HttpStatus.notFound);
        rest.complete();
        await sut.whole;
        await relay.offer(() async => 'the list of the next one');
        expect(await utf8.decodeStream(await get(sut.address)), '123456');
        expect(asked, 1);
      });

      test('is known to be read until that is over', () async {
        final rest = Completer<void>();
        answer = (response) async {
          response
            ..bufferOutput = false
            ..write('1' * 2000);
          await response.flush();
          await rest.future;
          await response.close();
        };
        final over = <String>[];
        final relay = LoopbackRelay()..onAnswered = (answer) => over.add('$answer');
        final sut = await relay.fetch(piece);

        final reading = await get(sut.address);
        await reading.first;

        expect('${relay.answers.single}', allOf(startsWith('piece for '), endsWith(' s (2 kB)')));
        expect(over, isEmpty);
        relay.hangUp();
        rest.complete();
        await pumpEventQueue();
        expect(relay.answers, isEmpty);
        expect(over.single, endsWith('(2 kB, hung up)'));
      });

      test('that the server has not begun with is not waited for either', () async {
        final begin = Completer<void>();
        answer = (response) async {
          await begin.future;
          await send(response);
        };
        final relay = LoopbackRelay();
        final sut = await relay.fetch(piece);
        final asking = get(sut.address);
        await Future<void>.delayed(const Duration(milliseconds: 100));

        relay.hangUp();

        expect((await asking.timeout(const Duration(seconds: 5))).statusCode, HttpStatus.badGateway);
        begin.complete();
        await sut.whole;
      });

      test('that the server does not have is not there', () async {
        answer = (response) async {
          response.statusCode = HttpStatus.notFound;
          await response.close();
        };
        final sut = await LoopbackRelay().fetch(piece);

        await expectLater(sut.whole, throwsA(isA<PlayerException>()));
        expect((await get(sut.address)).statusCode, HttpStatus.badGateway);
      });
    });

    test('answers with the newest list only, written anew each time', () async {
      final sut = LoopbackRelay();
      final old = await sut.offer(() async => 'old');
      var reads = 0;

      final uri = await sut.offer(() async => 'read ${++reads}');

      expect(uri.host, '127.0.0.1');
      expect(await utf8.decodeStream(await get(uri)), 'read 1');
      expect(await utf8.decodeStream(await get(uri)), 'read 2');
      expect((await get(old)).statusCode, HttpStatus.notFound);
    });

    test('lets go of a player that closes while it waits for a list', () async {
      final sut = LoopbackRelay();
      final uri = await sut.offer(() => Completer<String>().future);
      final asking = get(uri);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      sut.hangUp();

      expect((await asking.timeout(const Duration(seconds: 5))).statusCode, HttpStatus.notFound);
      expect((await get(uri).timeout(const Duration(seconds: 5))).statusCode, HttpStatus.notFound);
      expect(await utf8.decodeStream(await get(await sut.offer(() async => 'the next'))), 'the next');
    });

    test('offers a list under a name that no other app can guess', () async {
      final names = {
        for (var offer = 0; offer < 100; offer++) (await LoopbackRelay().offer(() async => 'with a token')).path,
      };

      expect(names, hasLength(100));
      expect(names, everyElement(matches(r'^/[0-9a-f]{32}\.m3u8$')));
    });

    test('offers a video in several qualities, and the list of each once the player wants it', () async {
      final sut = LoopbackRelay();
      final known = {3000000: 'pieces of 3'};

      final uri = await sut.offerQualities([3000000, 8000000], (bitrate) async => known[bitrate]);

      final list = (await utf8.decodeStream(await get(uri))).split('\n');
      expect(list.where((line) => line.startsWith('#EXT-X-STREAM-INF')), [
        '#EXT-X-STREAM-INF:BANDWIDTH=3000000',
        '#EXT-X-STREAM-INF:BANDWIDTH=8000000',
      ]);
      expect(list, contains('#EXT-X-INDEPENDENT-SEGMENTS'));
      final [first, second] = [...list.where((line) => !line.startsWith('#')).map(uri.resolve)];
      expect(await utf8.decodeStream(await get(first)), 'pieces of 3');
      expect((await get(second)).statusCode, HttpStatus.notFound);
      known[8000000] = 'pieces of 8';
      expect(await utf8.decodeStream(await get(second)), 'pieces of 8');
      await sut.offer(() async => 'another video');
      expect((await get(first)).statusCode, HttpStatus.notFound);
    });
  });

  group('LanDiscovery', () {
    test('reads what a server answers', () {
      final answer = utf8.encode('{"Address":"http://10.0.0.2:8096","Id":"s1","Name":"Home","EndpointAddress":null}');

      expect(LanDiscovery.parseAnswer(answer)?.address, 'http://10.0.0.2:8096');
    });

    test('accepts a published address without a scheme', () {
      final answer = utf8.encode('{"Address":"jelly.example.com","Id":"s1","Name":"Home","EndpointAddress":null}');

      expect(LanDiscovery.parseAnswer(answer)?.address, 'jelly.example.com');
    });

    const answer = '{"Address":"http://10.0.0.2:8096","Id":"s1","Name":"Home"}';
    for (final (name, answers, found) in [
      ('finds a server once the network is there', [null, null, answer], ['s1']),
      ('names a server once that answers every time', [answer, answer, answer], ['s1']),
      ('finds nothing without a network', [null, null, null], const <String>[]),
    ]) {
      test(name, () async {
        final sockets = [for (final answer in answers) _DatagramSocket(answer: answer)];
        var next = 0;
        final sut = LanDiscovery(interval: const Duration(milliseconds: 20), bind: () async => sockets[next++]);

        expect(await sut.search().map((server) => server.id).toList(), found);
        expect(sockets.where((socket) => socket.isOpen), isEmpty);
      });
    }

    test('ignores anything else', () {
      expect(LanDiscovery.parseAnswer([0xff, 0x00]), isNull);
      expect(LanDiscovery.parseAnswer(utf8.encode('{"Address":"not an address","Id":"s1","Name":"Home"}')), isNull);
    });
  });

  group('format', () {
    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      return loadStrings();
    });

    test('writes clocks and lengths', () {
      expect(formatClock(const Duration(minutes: 5, seconds: 9)), '5:09');
      expect(formatClock(const Duration(hours: 1, minutes: 5, seconds: 9)), '1:05:09');
      expect(formatRuntime(const Duration(minutes: 102)), '1h 42m');
      expect(formatRuntime(const Duration(seconds: 20)), '1m');
    });

    test('says how much is left', () {
      expect(formatLeft(const Duration(seconds: 20)), '1 min left');
      expect(formatLeft(const Duration(minutes: 59, seconds: 50)), '59 min left');
      expect(formatLeft(const Duration(minutes: 102)), '1h 42m left');
    });

    test('names resolutions of cropped films by their width', () {
      MediaStream video(int width, int height) => MediaStream({'Width': width, 'Height': height});

      expect(formatResolution(video(3840, 1600)), '4K');
      expect(formatResolution(video(1920, 800)), '1080p');
      expect(formatResolution(video(1440, 1080)), '1080p');
      expect(formatResolution(video(1280, 536)), '720p');
      expect(formatResolution(video(720, 576)), 'SD');
      expect(formatResolution(const MediaStream({})), isNull);
    });
  });
}
