import 'dart:async';
import 'dart:io';

import 'package:client/constants.dart';
import 'package:client/platform/shared/network_tables.dart';
import 'package:client/platform/tizen/tizen_capabilities.dart';
import 'package:client/platform/tizen/tizen_player.dart';
import 'package:client/platform/tizen/tv_apps.dart';
import 'package:client/platform/tizen/tv_facts.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:video_player_videohole/video_player.dart' show AudioTrack, Track;
import 'package:video_player_videohole/video_player_platform_interface.dart' as tizen;

import 'harness.dart';

class _FakeTizen extends tizen.VideoPlayerPlatform {
  final log = <String>[];
  final events = StreamController<tizen.VideoEvent>.broadcast(sync: true);
  Completer<void>? holdSeek;
  Completer<void>? holdSpeed;
  bool canSetSpeed = true;
  int audioCount = 0;
  late tizen.DataSource source;

  @override
  Stream<tizen.VideoEvent> videoEventsFor(int playerId) => events.stream;

  @override
  Future<int?> create(tizen.DataSource dataSource) async {
    source = dataSource;
    return 1;
  }

  @override
  Future<void> prepare(int playerId) async {}

  @override
  Future<void> play(int playerId) async => log.add('play');

  @override
  Future<void> pause(int playerId) async => log.add('pause');

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    log.add('seek ${position.inSeconds}');
    await holdSeek?.future;
  }

  @override
  Future<Duration> getPosition(int playerId) async => throw PlatformException(code: 'refused');

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {
    log.add('speed $speed');
    await holdSpeed?.future;
    if (!canSetSpeed) {
      throw PlatformException(code: 'refused');
    }
  }

  @override
  Future<bool> setDisplayGeometry(int playerId, int x, int y, int width, int height) async {
    log.add('picture $x $y $width $height');
    return true;
  }

  @override
  Future<List<AudioTrack>> getAudioTracks(int playerId) async => [
    for (var i = 0; i < audioCount; i++) AudioTrack(trackId: i, language: 'eng', channel: 2, bitrate: 0),
  ];

  @override
  Future<bool> setTrackSelection(int playerId, Track track) async {
    log.add('track ${track.trackId}');
    return true;
  }

  @override
  Future<void> dispose(int playerId) async => log.add('dispose');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeTizen player;
  late ValueNotifier<PictureShape> shape;
  late TizenPlayerSession sut;
  setUp(() {
    tizen.VideoPlayerPlatform.instance = player = _FakeTizen();
    shape = ValueNotifier(PictureShape.fit);
    sut = TizenPlayerSession(
      1,
      onPicture: (_) {},
      shape: shape,
      server: Uri(host: '192.168.1.1', port: 8096),
    );
  });

  for (final (name, isGrowing, limit) in [
    ('a film', false, defaultPrepareLimit),
    ('a channel, which may take long to come,', true, growingWaitLimit),
  ]) {
    testWidgets('gives up on $name in the end', (tester) async {
      final session = await TizenVideoPlayer().open(Uri.parse('http://server/a.m3u8'), isGrowing: isGrowing);
      Object? failure;
      unawaited(session.prepare().then<void>((_) {}, onError: (Object error) => failure = error));

      await tester.pump(limit - const Duration(seconds: 1));
      expect(failure, isNull);
      await tester.pump(const Duration(seconds: 1));

      expect(failure, isA<PlayerException>());
    });
  }

  test('asks under the name that the server converts the video for', () async {
    await TizenVideoPlayer().open(Uri.parse('http://server/a.m3u8'));

    expect(player.source.httpHeaders, {'User-Agent': videoAgent});
  });

  for (final (name, isGrowing, restart) in [('a film', false, 5000), ('a channel', true, 3000)]) {
    test('starts $name with little of it there, and says how much it takes after a stop', () async {
      await TizenVideoPlayer().open(Uri.parse('http://server/a.m3u8'), isGrowing: isGrowing);

      expect(player.source.playerOptions, {'prebufferMs': 3000, 'rebufferMs': restart});
    });
  }

  test('says so when the player does not know where it is', () async {
    await expectLater(sut.getPosition(), throwsA(isA<PlayerException>()));
  });

  test('takes an interruption by the TV for a failure', () async {
    final events = <PlayerEvent>[];
    sut.events.listen(events.add);
    player.events.add(tizen.VideoEvent(eventType: tizen.VideoEventType.initialized, size: const Size(1920, 1080)));

    player.events.addError(PlatformException(code: 'Media Player interrupted', message: 'Interrupted, code 5'));
    await pumpEventQueue();

    expect(events.single, isA<PlayerFailed>());
  });

  for (final (message, isRefusal) in [
    ('Not supported format', true),
    ('Not supported audio codec but video can be played', true),
    ('Streaming connection failed', false),
  ]) {
    test('takes "$message" for ${isRefusal ? 'a file that the TV does not know' : 'bad luck'}', () async {
      final event = sut.events.first;
      player.events.add(tizen.VideoEvent(eventType: tizen.VideoEventType.initialized, size: const Size(1920, 1080)));

      player.events.addError(PlatformException(code: 'Media Player error', message: message));

      expect((await event as PlayerFailed).isRefusal, isRefusal);
    });
  }

  test('counts what comes in over cable and Wi-Fi, and nothing the TV sends to itself', () {
    const table = '''
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 72585403  112044    0    0    0     0          0         0 72585403  112044    0    0    0     0       0          0
  eth0:      17       1    0    0    0     0          0         0        0       0    0    0    0     0       0          0
 wlan0:3635259581 2712045    0   12    0     0          0         0 95225083  843211    0    0    0     0       0          0
  p2p0:       5       0    0    0    0     0          0         0        0       0    0    0    0     0       0          0
''';

    expect(countReceived(table), 3635259598);
    expect(countReceived('Inter-|   Receive'), isNull);
  });

  test('finds what waits in the connections to the server, and nothing the TV sends to itself', () {
    const table = '''
  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 9F0AA8C0:2396 00000000:0000 0A 00000000:00FFFFFF 00:00000000 00000000  5001        0 95207 1 d5a576c0 250 0 0 10 0
   1: 0100007F:1B58 0100007F:D27B 01 00000000:00FFFFFF 00:00000000 00000000   451        0 265721 1 db6e8000 250 0 0 10 0
   2: 9F0AA8C0:B86B B80AA8C0:86CD 01 00000000:002687C0 00:00000000 00000000  5001        0 95653 1 cef344c0 250 0 0 10 0
   3: 9F0AA8C0:B85F B80AA8C0:86CD 01 00000000:00000010 00:00000000 00000000  5001        0 95654 1 cef344c0 250 0 0 10 0
''';
    const newer = '''
   6: 0000000000000000FFFF00000100007F:C1F7 0000000000000000FFFF00000100007F:2334 01 00000000:00FFFFFF 00:00000000 00000000  5001        0 29745 1 ce1706c0 52 10 24 10 -1
   7: 00000000000000000000000001000000:8D3D 00000000000000000000000001000000:2334 01 00000000:00FFFFFF 02:00002772 00000000  5001        0 107009 2 ce16f2c0 51 10 0 10 -1
   8: B80D01200000EE12D0A5CFD5A5902C58:AD58 B80D012082B66C0700000000991083C5:01BB 01 00000000:00300000 00:00000000 00000000  5001        0 568961 1 c4528d80 58 10 1 16 -1
''';

    const server = 0x86cd;
    const other = 443;
    expect(findWaiting(table, port: server), 0x2687c0);
    expect(findWaiting('$table$newer', port: server), 0x2687c0);
    expect(findWaiting('$table$newer', port: other), 0x300000);
    expect(findWaiting('$table$newer', port: 0x2334), isNull);
    expect(findWaiting('', port: server), isNull);
  });

  test('tells how much waits in the connection to its own server', () async {
    const tables = {
      '/proc/net/dev':
          '  eth0:    1000       1    0    0    0     0          0         0        0       0    0    0    0     0       0          0',
      '/proc/net/tcp': '''
   0: 9F0AA8C0:B86B 0101A8C0:1FA0 01 00000000:00000100 00:00000000 00000000  5001        0 95653 1 cef344c0 250 0 0 10 0
   1: 9F0AA8C0:B85F 08080808:1FA0 01 00000000:002DC6C0 00:00000000 00000000  5001        0 95654 1 cef344c0 250 0 0 10 0
   2: 9F0AA8C0:B85E 0101A8C0:01BB 01 00000000:003DC6C0 00:00000000 00000000  5001        0 95655 1 cef344c0 250 0 0 10 0
''',
    };
    final session = TizenPlayerSession(
      1,
      onPicture: (_) {},
      shape: shape,
      server: Uri(host: '192.168.1.1', port: 8096),
      readTable: (path) async => tables[path] ?? '',
    );

    expect((await session.getArrival()).received, 1000);
    // Until its address is known, others at the same port count as well.
    while ((await session.getArrival()).waiting == 0x2dc6c0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    expect((await session.getArrival()).waiting, 0x100);
  });

  test('leaves out what waits for other apps in connections to other servers at the same port', () {
    const table = '''
   2: 9F0AA8C0:B86B 0101A8C0:01BB 01 00000000:00000100 00:00000000 00000000  5001        0 95653 1 cef344c0 250 0 0 10 0
   3: 9F0AA8C0:B85F 08080808:01BB 01 00000000:002DC6C0 00:00000000 00000000  5001        0 95654 1 cef344c0 250 0 0 10 0
   6: 0000000000000000FFFF00009F0AA8C0:C1F7 0000000000000000FFFF00000201A8C0:01BB 01 00000000:00000200 00:00000000 00000000  5001        0 29745 1 ce1706c0 52 10 24 10 -1
   8: B80D01200000EE12D0A5CFD5A5902C58:AD58 B80D012082B66C0700000000991083C5:01BB 01 00000000:00000300 00:00000000 00000000  5001        0 568961 1 c4528d80 58 10 1 16 -1
''';
    int? find(List<String> addresses) =>
        findWaiting(table, port: 443, addresses: [...addresses.map(InternetAddress.new)]);

    expect(find(['192.168.1.1']), 0x100);
    expect(find(['192.168.1.2']), 0x200);
    expect(find(['2001:db8:76c:b682::c583:1099']), 0x300);
    expect(find(['192.168.1.1', '192.168.1.2']), 0x200);
    expect(find(['192.168.1.3']), isNull);
    expect(findWaiting(table, port: 443), 0x2dc6c0);
  });

  test('tells how many audio tracks the TV lists, and picks one of those', () async {
    player.audioCount = 3;

    expect(await sut.selectAudio((count) => count == 3 ? 2 : null), isTrue);
    expect(await sut.selectAudio((count) => null), isFalse);

    expect(player.log, ['track 2']);
  });

  test('is at the beginning already when it is sent there before it has played', () async {
    await sut.seek(Duration.zero);
    expect(player.log, isEmpty);

    await sut.play();
    await sut.seek(Duration.zero);
    expect(player.log, ['play', 'seek 0']);
  });

  test('goes back to the beginning after another jump', () async {
    await sut.seek(const Duration(minutes: 1));
    await sut.seek(Duration.zero);
    expect(player.log, ['seek 60', 'seek 0']);
  });

  group('the speed', () {
    test('is normal for every pause and seek, which the player refuses otherwise', () async {
      await sut.play();
      await sut.setSpeed(1.5);
      await sut.seek(const Duration(seconds: 60));
      await sut.pause();
      await sut.play();

      expect(player.log, [
        'play',
        'speed 1.5',
        'speed 1.0',
        'seek 60',
        'speed 1.5',
        'speed 1.0',
        'pause',
        'play',
        'speed 1.5',
      ]);
    });

    test('stays normal when a pause comes during the seek', () async {
      await sut.play();
      await sut.setSpeed(1.5);
      player.holdSeek = Completer();
      final seeking = sut.seek(const Duration(seconds: 60));
      await pumpEventQueue();
      final pausing = sut.pause();
      player.holdSeek!.complete();
      await (seeking, pausing).wait;

      expect(player.log.last, 'pause');
    });

    test('is refused honestly', () async {
      player.canSetSpeed = false;
      await sut.play();

      expect(await sut.setSpeed(1.5), isFalse);
    });
  });

  group('while the player is still busy with the speed', () {
    late Completer<void> answer;
    Future<void> begin({double speed = 1}) async {
      await sut.play();
      await sut.setSpeed(speed);
      player.log.clear();
      answer = player.holdSpeed = Completer();
    }

    Future<void> end() async {
      player.holdSpeed = null;
      answer.complete();
      await pumpEventQueue();
    }

    test('a pause that was taken back is not made after all', () async {
      await begin(speed: 1.5);
      unawaited(sut.pause());
      await pumpEventQueue();
      unawaited(sut.play());
      await pumpEventQueue();

      await end();

      expect(player.log, isNot(contains('pause')));
      expect(player.log.lastWhere((entry) => entry.startsWith('speed')), 'speed 1.5');
    });

    test('a pause waits for the jump that came after it', () async {
      await begin(speed: 1.5);
      final jump = player.holdSeek = Completer();
      unawaited(sut.pause());
      await pumpEventQueue();
      unawaited(sut.seek(const Duration(seconds: 60)));
      await end();
      expect(player.log, ['speed 1.0', 'seek 60']);

      jump.complete();
      await pumpEventQueue();

      expect(player.log, ['speed 1.0', 'seek 60', 'pause']);
    });

    test('a jump is still made at the normal one', () async {
      await begin();
      unawaited(sut.setSpeed(1.5));
      await pumpEventQueue();
      unawaited(sut.seek(const Duration(seconds: 60)));
      await end();

      expect(player.log, ['speed 1.5', 'speed 1.0', 'seek 60', 'speed 1.5']);
    });

    test('the last one chosen counts', () async {
      await begin();
      unawaited(sut.setSpeed(2));
      await pumpEventQueue();
      unawaited(sut.setSpeed(1));
      await end();

      expect(player.log, ['speed 2.0', 'speed 1.0']);
    });

    test('one that is refused can be asked for again', () async {
      await begin();
      player.canSetSpeed = false;
      final answers = [sut.setSpeed(1.5), sut.setSpeed(2)].wait;
      await end();
      expect(await answers, [false, false]);
      player.canSetSpeed = true;

      expect(await sut.setSpeed(2), isTrue);
      expect(player.log, ['speed 1.5', 'speed 2.0', 'speed 2.0']);
    });
  });

  group('during a jump, which the player lets nobody disturb,', () {
    late Completer<void> jump;
    setUp(() async {
      await sut.play();
      jump = player.holdSeek = Completer();
      unawaited(sut.seek(const Duration(seconds: 60)));
      await pumpEventQueue();
      player.log.clear();
    });

    for (final (name, wish) in [('a pause waits', 'pause'), ('only the last of several wishes counts', 'play')]) {
      test(name, () async {
        unawaited(sut.pause());
        if (wish == 'play') {
          unawaited(sut.play());
        }
        await pumpEventQueue();
        expect(player.log, isEmpty);

        jump.complete();
        await pumpEventQueue();

        expect(player.log.toSet(), {wish});
      });
    }

    test('another audio track waits', () async {
      player.audioCount = 2;
      final picked = sut.selectAudio((_) => 1);
      await pumpEventQueue();
      expect(player.log, isEmpty);

      jump.complete();

      expect(await picked, isTrue);
    });

    test('closing it ends the wait', () async {
      final ended = expectLater(sut.pause(), throwsA(isA<PlayerException>()));

      await sut.close();

      await ended;
      expect(player.log, ['dispose']);
    });
  });

  test('the picture changes shape while it plays, and not after it was closed', () async {
    player.events.add(tizen.VideoEvent(eventType: tizen.VideoEventType.initialized, size: const Size(1920, 800)));
    shape.value = PictureShape.stretch;
    await sut.close();
    shape.value = PictureShape.zoom;

    expect(player.log.where((entry) => entry.startsWith('picture')), hasLength(2));
  });

  test('the picture gets the shape the server knows of, not that of its pixels', () async {
    TizenPlayerSession(
      1,
      onPicture: (_) {},
      shape: shape,
      server: Uri(host: '192.168.1.1', port: 8096),
      aspectRatio: 16 / 9,
    );

    player.events.add(tizen.VideoEvent(eventType: tizen.VideoEventType.initialized, size: const Size(720, 576)));

    final screen = TestWidgetsFlutterBinding.instance.platformDispatcher.views.first.physicalSize;
    final height = (screen.width * 9 / 16).round();
    expect(player.log.last, 'picture 0 ${((screen.height - height) / 2).round()} ${screen.width.round()} $height');
  });

  group('tizenCapabilities', () {
    for (final (version, limit) in [('5.5', 32), ('6.0', 32), ('6.5', null), ('10.0', null), ('', 32)]) {
      test('allows ${limit ?? 'any number of'} tracks on version "$version"', () {
        expect(tizenCapabilities(TvFacts(platformVersion: version)).maxStreams, limit);
      });
    }

    /// What a TV says yes to: each codec up to a size, a depth, and so many pictures a second at each width.
    PlaybackCapabilities answering(
      Map<String, ({int width, int bits, Map<int, int> rates})> video, {
      List<String> sound = const ['AAC'],
      int? panelWidth,
    }) => tizenCapabilities(
      TvFacts(
        panelWidth: panelWidth,
        decoders: TvDecoders(
          video: {
            for (final question in videoQuestions)
              if (video[question.codec] case final decoder?
                  when question.width <= decoder.width &&
                      question.bits <= decoder.bits &&
                      question.perSecond <= decoder.rates[question.width]!)
                question,
          },
          sound: {...sound},
        ),
      ),
    );
    VideoSupport? find(PlaybackCapabilities capabilities, String codec) =>
        capabilities.video.where((video) => video.codec == codec).firstOrNull;

    test('asks the TV each question once, though it has one name for several codecs', () {
      expect(videoQuestions, hasLength({...videoQuestions}.length));
      expect(soundQuestions, hasLength({...soundQuestions}.length));

      final windows = answering({
        'WMV': (width: 1920, bits: 8, rates: {1920: 60}),
      });
      expect([for (final video in windows.video) video.codec], ['vc1', 'wmv3', 'wmv2']);
    });

    test('goes as far as the TV says for each codec', () {
      final capabilities = answering({
        'HEVC': (width: 4096, bits: 10, rates: {1920: 120, 3840: 120, 4096: 60}),
        'H264': (width: 3840, bits: 8, rates: {1920: 60, 3840: 30}),
      });

      final (hevc, h264) = (find(capabilities, 'hevc')!, find(capabilities, 'h264')!);
      expect((hevc.maxWidth, hevc.maxHeight, hevc.maxBitDepth), (4096, 2160, 10));
      expect(hevc.rates, [(above: 0, perSecond: 120), (above: 3840, perSecond: 60)]);
      expect((h264.maxWidth, h264.maxHeight, h264.maxBitDepth), (3840, 2160, 8));
      expect(h264.rates, [(above: 0, perSecond: 60), (above: 1920, perSecond: 30)]);
      expect(capabilities.video, hasLength(2));
    });

    test('takes 4K at a high rate on a TV that does 8K at a lower one', () {
      final capabilities = answering({
        'HEVC': (width: 7680, bits: 10, rates: {1920: 120, 3840: 120, 4096: 120, 7680: 60}),
      });

      final hevc = find(capabilities, 'hevc')!;
      expect(hevc.maxWidth, 7680);
      expect(hevc.rates, [(above: 0, perSecond: 120), (above: 4096, perSecond: 60)]);
    });

    for (final (rate, level) in [(30, 51), (60, 52)]) {
      test('takes level $level of H.264 on a TV that decodes $rate pictures a second in 4K', () {
        final capabilities = answering({
          'H264': (width: 4096, bits: 8, rates: {1920: 60, 3840: rate, 4096: 30}),
        });

        expect(find(capabilities, 'h264')!.maxLevel, level);
      });
    }

    test('asks for no more than a TV without 4K shows, whatever its chip decodes', () {
      final capabilities = answering({
        'HEVC': (width: 4096, bits: 10, rates: {1920: 60, 3840: 60, 4096: 60}),
      }, panelWidth: 1920);

      final hevc = find(capabilities, 'hevc')!;
      expect((hevc.maxWidth, hevc.maxHeight), (1920, 1080));
      expect(hevc.rates, [(above: 0, perSecond: 60)]);
    });

    test('has HEVC in full colour converted, which it takes and does not show', () {
      final capabilities = tizenCapabilities(const TvFacts());

      expect(find(capabilities, 'hevc')!.profiles, ['Main', 'Main 10']);
      expect(find(capabilities, 'h264')!.profiles, isEmpty);
    });

    test('keeps to the levels of a TV without 4K', () {
      final capabilities = answering({
        'HEVC': (width: 1920, bits: 10, rates: {1920: 60}),
        'H264': (width: 1920, bits: 8, rates: {1920: 60}),
      });

      final (hevc, h264) = (find(capabilities, 'hevc')!, find(capabilities, 'h264')!);
      expect((hevc.maxWidth, hevc.maxHeight, hevc.maxLevel), (1920, 1080, 123));
      expect((h264.maxWidth, h264.maxHeight, h264.maxLevel), (1920, 1080, 42));
      expect(h264.rates, [(above: 0, perSecond: 60)]);
    });

    test('knows where the player and the chip differ about sound', () {
      final sound = answering({}, sound: ['AAC', 'E-AC3', 'MPEG', 'TrueHD']).audioCodecs;

      expect(sound, ['aac', 'eac3', 'mp3', 'mp2', 'flac']);
    });

    for (final (sound, codec) in [
      (['AAC', 'AC3'], 'ac3'),
      (['AAC'], null),
    ]) {
      test('has surround sound converted to $codec on a TV that plays ${sound.join(' and ')}', () {
        final capabilities = answering({}, sound: sound);

        expect(capabilities.surroundCodec, codec);
        expect(capabilities.segmentAudioCodecs.first, 'aac');
      });
    }

    test('knows that the player begins every list at its beginning', () {
      expect(tizenCapabilities(const TvFacts()).beginsAnywhere, isFalse);
    });

    test('takes Windows Media files only with the video that the TV decodes', () {
      final all = tizenCapabilities(const TvFacts());
      final none = answering({
        'H264': (width: 1920, bits: 8, rates: {1920: 60}),
      });

      expect(all.codecsIn['asf'], ['vc1', 'wmv3', 'wmv2']);
      expect(all.containers, isNot(contains('asf')));
      expect(none.codecsIn, isEmpty);
    });

    test('never takes Dolby Vision that has no other picture in it', () {
      final capabilities = tizenCapabilities(const TvFacts());

      final ranges = [for (final video in capabilities.video) ...video.ranges.followedBy(video.rangesInFiles)];
      expect(ranges, contains(VideoRangeType.doviWithEL));
      expect(ranges, isNot(contains(VideoRangeType.dovi)));
    });

    for (final (hdr, hdr10Plus, isTaken) in [
      (true, null, true),
      (true, false, true),
      (null, null, true),
      (false, true, true),
      (false, null, false),
      (false, false, false),
    ]) {
      test('${isTaken ? 'takes' : 'has converted'} HDR when the TV says $hdr to it and $hdr10Plus to HDR10+', () {
        final capabilities = tizenCapabilities(TvFacts(hasHdr: hdr, hasHdr10Plus: hdr10Plus));

        for (final codec in ['hevc', 'av1', 'vp9']) {
          final video = find(capabilities, codec)!;
          expect(video.ranges, isTaken ? contains(VideoRangeType.hdr10) : [VideoRangeType.sdr]);
          expect(video.rangesInFiles, isTaken && codec == 'hevc' ? isNotEmpty : isEmpty);
        }
        expect(capabilities.hdr, [
          if (isTaken) ...[VideoRangeType.hdr10, if (hdr10Plus != false) VideoRangeType.hdr10Plus, VideoRangeType.hlg],
        ]);
      });
    }

    for (final (panel, width) in [(null, 3840), (3840, 3840), (7680, 3840), (1920, 1920), (1366, 1920)]) {
      test('goes by what Samsung publishes when a TV with a panel of $panel does not answer', () {
        final capabilities = tizenCapabilities(TvFacts(panelWidth: panel));

        expect(find(capabilities, 'hevc')!.maxWidth, width);
        expect(find(capabilities, 'mpeg2video')!.maxWidth, 1920);
        expect(capabilities.audioCodecs, containsAll(['aac', 'eac3', 'flac', 'opus']));
      });
    }
  });

  group('open', () {
    final page = Uri.parse('https://www.youtube.com/watch?v=a1');

    /// Which apps were asked for, on a TV that only has [app].
    Future<(bool, List<Object?>)> open({required bool Function(Object? app) has}) async {
      final asked = <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('client/device'),
        (call) async {
          final wish = call.arguments as Map<Object?, Object?>;
          expect((call.method, wish['page']), ('open', '$page'));
          asked.add(wish['app']);
          return has(wish['app']) ? null : throw PlatformException(code: 'error', message: 'No such app');
        },
      );
      return (await TvApps(MemoryLogger()).open(page), asked);
    }

    for (final (name, has, isOpen, count) in [
      ('starts the YouTube app of the TV', (Object? app) => app == '111299001912', true, 1),
      ('knows it by its other name', (Object? app) => app == '9Ur5IzDKqV.TizenYouTube', true, 2),
      ('leaves it to the browser without one', (Object? app) => app == null, true, 3),
      ('says when nothing opened', (Object? app) => false, false, 3),
    ]) {
      test(name, () async {
        final (opened, asked) = await open(has: has);

        expect((opened, asked.length), (isOpen, count));
      });
    }
  });

  group('askDecoders', () {
    const hevc = (codec: 'HEVC', bits: 10, width: 3840, height: 2160, perSecond: 60);
    const vp9 = (codec: 'VP9', bits: 10, width: 3840, height: 2160, perSecond: 60);
    late MemoryStore store;
    late List<Object?> asked;

    void answer(Object? Function(List<Object?> video, List<Object?> sound) answers) {
      asked = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('client/device'),
        (call) async {
          asked.add(call.method);
          final questions = call.arguments as Map<Object?, Object?>;
          return answers(questions['video']! as List<Object?>, questions['sound']! as List<Object?>);
        },
      );
    }

    Future<TvDecoders?> ask({String software = 'one', List<VideoQuestion> video = const [hevc, vp9]}) =>
        const TvDevice().askDecoders(video: video, sound: const ['AC3', 'DTS'], store: store, software: software);
    Map<String, List<bool>> honest(List<Object?> video, List<Object?> sound) => {
      'video': [for (final question in video.cast<List<Object?>>()) question.first == 'HEVC'],
      'sound': [for (final codec in sound) codec == 'AAC' || codec == 'AC3'],
    };

    setUp(() => store = MemoryStore());

    test('returns what the TV said yes to', () async {
      answer(honest);

      final decoders = (await ask())!;

      expect(decoders.video, contains(hevc));
      expect(decoders.video, isNot(contains(vp9)));
      expect(decoders.sound, contains('AC3'));
      expect(decoders.sound, isNot(contains('DTS')));
    });

    test('asks once, and again when the TV or the questions are new', () async {
      answer(honest);
      await ask();

      final kept = (await ask())!;
      expect(asked, hasLength(1));
      expect(kept.video, contains(hevc));
      expect(kept.video, isNot(contains(vp9)));
      expect(kept.sound, contains('AC3'));

      await ask(software: 'two');
      expect(asked, hasLength(2));

      await ask(software: 'two', video: [vp9, hevc]);
      expect(asked, hasLength(3));
    });

    for (final (name, isYes) in [('yes', true), ('no', false)]) {
      test('takes a TV that says $name to everything for one that does not answer', () async {
        answer(
          (video, sound) => {
            'video': [for (final _ in video) isYes],
            'sound': [for (final _ in sound) isYes],
          },
        );

        expect(await ask(), isNull);
      });
    }

    test('returns nothing on a TV without a list, and does not ask it again', () async {
      answer((_, _) => null);

      expect(await ask(), isNull);
      expect(await ask(), isNull);
      expect(asked, hasLength(1));
    });

    test('stops asking a TV where the app ended twice over it, until the TV has new software', () async {
      answer((_, _) => throw PlatformException(code: 'ended'));
      for (var start = 0; start < 3; start++) {
        await ask().then<void>((_) {}, onError: (_) {});
      }
      expect(asked, hasLength(2));

      answer(honest);
      expect(await ask(), isNull);
      expect(await ask(software: 'two'), isNotNull);
    });
  });
}
