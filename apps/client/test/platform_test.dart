import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:client/format.dart';
import 'package:client/i18n.dart';
import 'package:client/platform/shared/file_store.dart';
import 'package:client/platform/shared/lan_discovery.dart';
import 'package:client/platform/shared/playlist_relay.dart';
import 'package:client/platform/tizen/tizen_player.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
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

    test('starts empty when the file is damaged', () async {
      File('${folder.path}/settings.json').writeAsStringSync('{"a": ');

      expect((await FileStore.open(folder)).read('a'), isNull);
    });
  });

  group('LoopbackRelay', () {
    late HttpServer server;
    late Uri address;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      address = Uri.http('${server.address.address}:${server.port}', '/live.m3u8');
      server.listen((request) {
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
      await expectLater(sut.read(address.resolve('/other')), throwsA(isA<PlayerException>()));
      await server.close(force: true);
      await expectLater(sut.read(address), throwsA(isA<PlayerException>()));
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

  group('displaySize', () {
    const wide = 16 / 9;
    for (final (name, stored, aspectRatio, shown) in [
      ('a DVD from Europe', const Size(720, 576), wide, const Size(1024, 576)),
      ('a DVD from America', const Size(720, 480), wide, const Size(480 * wide, 480)),
      ('an old programme', const Size(720, 576), 4 / 3, const Size(768, 576)),
      ('an HD broadcast', const Size(1440, 1080), wide, const Size(1920, 1080)),
      ('a DVD the server has converted', const Size(1024, 576), wide, const Size(1024, 576)),
      ('a film whose shape is rounded', const Size(1920, 804), 2.4, const Size(1920, 804)),
      ('a video of unknown shape', const Size(720, 576), null, const Size(720, 576)),
      ('a video of unknown size', Size.zero, wide, Size.zero),
    ]) {
      test('is right for $name', () {
        expect(displaySize(stored, aspectRatio: aspectRatio), within(distance: 0.01, from: shown));
      });
    }
  });

  group('pictureArea', () {
    const screen = Size(1920, 1080);
    for (final (picture, area) in [
      (const Size(3840, 2160), const Rect.fromLTWH(0, 0, 1920, 1080)),
      (const Size(1920, 800), const Rect.fromLTWH(0, 140, 1920, 800)),
      (const Size(720, 540), const Rect.fromLTWH(240, 0, 1440, 1080)),
      (Size.zero, const Rect.fromLTWH(0, 0, 1920, 1080)),
    ]) {
      test('fits $picture without stretching it', () {
        expect(pictureArea(picture: picture, screen: screen), area);
      });
    }

    test('fills the screen by cutting off edges or by stretching', () {
      Rect fill(PictureShape shape) => pictureArea(picture: const Size(1440, 1080), screen: screen, shape: shape);

      expect(fill(PictureShape.zoom), const Rect.fromLTWH(0, -180, 1920, 1440));
      expect(fill(PictureShape.stretch), Offset.zero & screen);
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
