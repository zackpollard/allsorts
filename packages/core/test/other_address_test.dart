import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_time.dart';
import 'fakes.dart';
import 'playback_test.dart' show TestContext;

final _home = Uri.parse('http://home:8096');
final _outside = Uri.parse('https://films.example.org');

class _Lines implements ApiSocketConnector {
  final lines = <_Line>[];
  Completer<void>? hold;

  @override
  Future<ApiSocket> connect(Uri uri, Map<String, String> headers) async {
    final line = _Line(uri);
    lines.add(line);
    await hold?.future;
    return line;
  }
}

class _Line implements ApiSocket {
  _Line(this.uri);

  final Uri uri;
  final _incoming = StreamController<Object?>();

  bool get isClosed => _incoming.isClosed;

  @override
  Stream<Object?> get messages => _incoming.stream;

  @override
  void send(Object message) {}

  @override
  Future<void> close() async => unawaited(_incoming.close());
}

/// What is under way when the server is found at another of its addresses.
void main() {
  late Uri answering;
  late KnownAddresses addresses;
  setUp(() {
    answering = _home;
    addresses = KnownAddresses([
      _home,
      _outside,
    ], check: (address) async => address == answering ? null : const ServerUnreachable(''));
  });

  Future<void> move() async {
    answering = _outside;
    await addresses.confirm();
    await pumpEventQueue();
  }

  test('the line for events is opened there at once', () async {
    final connector = _Lines();
    final server = FakeServer({'GET /Users/Me': <String, Object?>{}});
    final sut = ServerEvents(
      client: server.client(route: addresses),
      connector: connector,
      logger: MemoryLogger(),
    )..open();
    addTearDown(sut.close);
    await pumpEventQueue();
    expect((connector.lines.single.uri, sut.isConnected.value), (Uri.parse('$_home/socket'), true));

    await move();

    expect(connector.lines.map((line) => line.uri.host), ['home', 'films.example.org']);
    expect(connector.lines.first.isClosed, isTrue);
    expect((sut.isConnected.value, sut.gaps.value), (true, 1));
  });

  test('the line for events does not keep asking where the server is while it is open', () {
    final time = FakeTime();
    return time.run(() async {
      final checks = <Uri>[];
      final sut = ServerEvents(
        client: FakeServer({'GET /Users/Me': <String, Object?>{}}).client(
          route: KnownAddresses(
            [_home, _outside],
            check: (address) async {
              checks.add(address);
              return null;
            },
          ),
        ),
        connector: _Lines(),
        logger: MemoryLogger(),
      )..open();
      await time.pass(addressDoubtDelay * 2);
      checks.clear();

      await time.pass(addressDoubtDelay * 5);

      expect(sut.isConnected.value, isTrue);
      expect(checks, isEmpty);
      await sut.close();
    });
  });

  test('a line that was still being opened at the old address stays open for nobody', () async {
    final connector = _Lines()..hold = Completer();
    final server = FakeServer({'GET /Users/Me': <String, Object?>{}});
    final sut = ServerEvents(
      client: server.client(route: addresses),
      connector: connector,
      logger: MemoryLogger(),
    )..open();
    addTearDown(sut.close);
    await pumpEventQueue();

    await move();
    connector.hold!.complete();
    await pumpEventQueue();

    expect(connector.lines.map((line) => line.isClosed), [true, false]);
    expect(sut.isConnected.value, isTrue);
  });

  test('a line that nobody wants any more is not opened again', () async {
    final connector = _Lines();
    final sut = ServerEvents(
      client: FakeServer().client(route: addresses),
      connector: connector,
      logger: MemoryLogger(),
    )..open();
    await pumpEventQueue();
    await sut.close();

    await move();

    expect(connector.lines, hasLength(1));
  });

  test('a file is read on from there', () async {
    final bytes = Uint8List.fromList([for (var i = 0; i < fileBlockBytes * 3; i++) i % 251]);
    final seen = <String>[];
    final files = FakeFiles({'b1': bytes});
    final client = FakeServer().client(route: addresses);
    final sut = await RemoteFile.open(files, () {
      seen.add(client.baseUrl.host);
      return client.resolve('/Items/b1/File');
    }, client: client);

    await move();

    expect(
      await sut.read(fileBlockBytes * 2, fileBlockBytes * 2 + 5),
      bytes.sublist(fileBlockBytes * 2, fileBlockBytes * 2 + 5),
    );
    expect(seen.toSet(), {'home', 'films.example.org'});
  });

  test('how good videos may be goes by the line there', () async {
    final server = FakeServer({
      'GET /System/Endpoint': (ApiRequest request) => {'IsInNetwork': request.uri.host == 'home'},
    });
    final device = DevicePreferences(MemoryStore())
      ..quality.value = const Quality.upTo(80000000)
      ..qualityAway.value = const Quality.upTo(4000000);
    final sut = Connection(
      client: server.client(route: addresses),
      device: device,
      logger: MemoryLogger(),
    );
    expect((await sut.getLimit()).chosen, 80000000);

    await move();

    expect((await sut.getLimit()).chosen, 4000000);
  });

  for (final (what, source, isGivenBack) in [
    ('a channel', {'Id': 'live1', 'LiveStreamId': 'tuner1'}, true),
    ('a film', {'Id': 'film1'}, false),
  ]) {
    test(
      '$what that was being opened at the old address leaves ${isGivenBack ? 'a tuner' : 'nothing'} to give back',
      () async {
        final opened = {
          'PlaySessionId': 'session1',
          'MediaSources': [source],
        };
        final first = Completer<Object?>();
        final server = FakeServer({
          'POST $_home/Items/item1/PlaybackInfo': first,
          'POST $_outside/Items/item1/PlaybackInfo': opened,
          'POST /LiveStreams/Close': 204,
        });
        final opening = server
            .client(route: addresses)
            .mediaInfo
            .getPostedPlaybackInfo(itemId: 'item1', body: PlaybackInfoDto.of(autoOpenLiveStream: true));
        await pumpEventQueue();

        await move();
        expect((await opening).mediaSources.single.id, source['Id']);
        expect(server.to('/LiveStreams/Close'), isEmpty);
        first.complete(opened);
        await pumpEventQueue();

        expect(server.to('/LiveStreams/Close').map((request) => '${request.uri}'), [
          if (isGivenBack) '$_outside/LiveStreams/Close?liveStreamId=tuner1',
        ]);
      },
    );
  }

  group('a video', () {
    const place = Duration(minutes: 3);

    Future<TestContext> play({String container = 'mov,mp4'}) async {
      final ctx = TestContext(route: addresses, container: container);
      await ctx.sut.start(ctx.item);
      await ctx.settle();
      await ctx.advance(place);
      return ctx;
    }

    void expectMoved(TestContext ctx, {bool isConverted = false}) {
      final [first, last] = ctx.player.sessions;
      expect((first.uri.host, last.uri.host), ('home', 'films.example.org'));
      expect(last.log, contains('seek ${place.inSeconds}'));
      expect(last.isConverted, isConverted);
      expect(ctx.sut.state.value.phase, PlaybackPhase.playing);
    }

    test('goes on at the same place when it breaks off', () async {
      final ctx = await play();
      answering = _outside;

      ctx.player.current.emit(const PlayerFailed('gone'));
      await pumpEventQueue();

      expectMoved(ctx);
    });

    test('goes on in the same way when it breaks off right after it began', () async {
      final ctx = TestContext(route: addresses);
      await ctx.sut.start(ctx.item);
      await ctx.settle();
      answering = _outside;

      ctx.player.current.emit(const PlayerFailed('gone'));
      await pumpEventQueue();

      expect(ctx.player.sessions.map((session) => (session.uri.host, session.isConverted)), [
        ('home', false),
        ('films.example.org', false),
      ]);
    });

    test('does not stand still for long, and gets no worse', () async {
      final ctx = await play();
      await move();

      await ctx.advance(const Duration(seconds: 1), isMoving: false);

      expectMoved(ctx);
      expect(ctx.sut.state.value.isStalled, isFalse);
    });

    for (final (name, isKnown) in [('after', true), ('before', false)]) {
      test(
        'without an index goes on as from any other place when a jump never ends $name the server was found',
        () async {
          final ctx = await play(container: 'ts');
          isKnown ? await move() : answering = _outside;
          ctx.player.current.holdSeek = Completer();
          unawaited(ctx.sut.seekTo(place));

          await ctx.advance(seekLimit, isMoving: false);

          expectMoved(ctx, isConverted: true);
          expect(ctx.notices, isEmpty);
        },
      );
    }

    test('is left alone while it still comes from the old address', () async {
      final ctx = await play();
      await move();

      await ctx.advance(const Duration(seconds: 5));

      expect(ctx.player.sessions, hasLength(1));
    });

    test('that someone stopped meanwhile does not come back', () async {
      final ctx = await play();

      ctx.player.current.emit(const PlayerFailed('gone'));
      await ctx.sut.stop();
      await pumpEventQueue();

      expect(ctx.player.sessions, hasLength(1));
    });

    test('of a channel waits until the server has ended what it was sending', () async {
      final timers = HeldTimers();
      final stopping = Completer<Object?>();
      final ctx = TestContext(
        route: addresses,
        playbackInfo: {
          'PlaySessionId': 'session1',
          'MediaSources': [
            {
              'Id': 'live1',
              'LiveStreamId': 'tuner1',
              'IsInfiniteStream': true,
              'Container': 'ts',
              'TranscodingUrl': '/videos/item1/live.m3u8',
            },
          ],
        },
      );
      ctx.server.answers['POST /Sessions/Playing/Stopped'] = stopping;
      const channel = BaseItemDto({
        'Id': 'item1',
        'Type': 'TvChannel',
        'MediaType': 'Video',
        'MediaSources': [
          {'Id': 'item1', 'Type': 'Placeholder', 'IsInfiniteStream': true},
        ],
      });
      await timers.run(() => ctx.sut.start(channel));
      answering = _outside;

      await timers.run(() async => ctx.player.current.emit(const PlayerFailed('gone')));
      await timers.elapse(tunerReturnLimit);
      expect(ctx.server.to('/Items/item1/PlaybackInfo'), hasLength(1));
      stopping.complete(null);
      await ctx.settle();

      expect(ctx.player.sessions.map((session) => session.uri.host), ['home', 'films.example.org']);
    });
  });
}
