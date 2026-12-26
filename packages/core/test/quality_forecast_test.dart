import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fakes.dart';
import 'phones.dart';

const _hour = 3600;
const _letters = {'h264': 'avc1.640028', 'hevc': 'hvc1.1.4.L150.B0', 'av1': 'av01.0.08M.08'};

MediaSourceInfo _file({
  String codec = 'h264',
  int width = 1920,
  int height = 1080,
  int bitrate = 8000000,
  String sound = 'aac',
  bool isChannel = false,
}) => MediaSourceInfo({
  'Id': 'file',
  'Container': 'mkv',
  'Size': isChannel ? null : bitrate * _hour ~/ 8,
  'Bitrate': bitrate,
  'RunTimeTicks': isChannel ? null : _hour * 10000000,
  'IsInfiniteStream': isChannel,
  'DefaultAudioStreamIndex': 1,
  'MediaStreams': [
    {
      'Type': 'Video',
      'Index': 0,
      'Codec': codec,
      'Width': width,
      'Height': height,
      'BitRate': bitrate - 200000,
      'ReferenceFrameRate': 24,
    },
    {'Type': 'Audio', 'Index': 1, 'Codec': sound, 'Channels': 2, 'BitRate': 200000},
    {'Type': 'Audio', 'Index': 2, 'Codec': 'aac', 'Channels': 2, 'BitRate': 200000},
  ],
});

/// A server that says what it makes as Jellyfin does: the first codec that its owner lets it, and fewer lines for few bits.
class _Server extends FakeServer implements FileReader {
  _Server() {
    answers['POST /Items/film/PlaybackInfo'] = (ApiRequest request) {
      final question = request.body! as Map<String, Object?>;
      final profile = question['DeviceProfile']! as Map<String, Object?>;
      final wish = (profile['TranscodingProfiles']! as List<Object?>).first! as Map<String, Object?>;
      final isPlayed =
          question['EnableDirectPlay'] == true && file.bitrate! <= (question['MaxStreamingBitrate']! as int);
      return {
        'MediaSources': [
          if (hasAnswer)
            {
              ...file.json,
              'SupportsDirectPlay': isPlayed && canPlay,
              if (!isPlayed || !canPlay)
                'TranscodingUrl':
                    '/videos/film/master.m3u8?VideoCodec=${wish['VideoCodec']}&AudioBitrate=200000'
                    '&VideoBitrate=${(question['MaxStreamingBitrate']! as int) - 200000}',
            },
        ],
      };
    };
  }

  MediaSourceInfo file = _file();
  Set<String> switchedOff = {};
  bool canPlay = true;
  bool hasAnswer = true;
  Completer<void>? hold;

  /// What it says to the next questions for a list of versions instead of an answer.
  final failures = <int>[];
  final lists = <Uri>[];

  @override
  bool isHere(Uri uri) => false;

  @override
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  }) async {
    lists.add(uri);
    await hold?.future;
    if (failures.isNotEmpty) {
      throw RequestRejected(failures.removeAt(0), uri.path);
    }

    final asked = uri.queryParameters;
    final codec = asked['VideoCodec']!.split(',').firstWhere((codec) => !switchedOff.contains(codec));
    final most = int.parse(asked['MaxWidth'] ?? '${file.videoStream!.width}');
    final width = int.parse(asked['VideoBitrate']!) < 1500000 ? 1280 : most;
    final height = file.videoStream!.height! * width ~/ file.videoStream!.width!;
    final text =
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=${asked['VideoBitrate']},AVERAGE-BANDWIDTH=1,'
        'CODECS="${_letters[codec]},mp4a.40.2",RESOLUTION=${width}x$height,FRAME-RATE=24\nmain.m3u8\n';
    return FilePart(bytes: utf8.encode(text), start: 0, total: text.length);
  }
}

void main() {
  late _Server server;
  UserPolicy? policy;
  late QualityForecaster sut;
  const item = BaseItemDto({'Id': 'film', 'Type': 'Movie'});

  setUp(() {
    server = _Server();
    policy = null;
    sut = QualityForecaster(
      client: server.client(),
      planner: PlaybackPlanner(client: server.client(), findCapabilities: () => iphone, findPolicy: () => policy),
      files: server,
    );
  });

  Future<QualityForecast> ask(CustomQuality custom) => sut.ask(item, server.file, quality: Quality.custom(custom));

  group('a new picture', () {
    test('has the codec and the size that somebody chose', () async {
      server.file = _file(width: 3840, height: 1608, bitrate: 24000000);

      final forecast = await ask(const CustomQuality(codec: 'hevc', lines: 720, most: 3000000));

      expect(forecast.delivery, Delivery.converted);
      expect(forecast.facts, const StreamFacts(codec: 'hevc', width: 1280, height: 536, bitrate: 858636));
      expect(forecast.gaps, isEmpty);
    });

    test('has at most as many bytes as somebody allows', () async {
      final forecast = await ask(const CustomQuality(codec: 'av1', most: 3000000));

      expect(forecast.size, 3000000 * _hour ~/ 8);
    });

    test('has fewer bytes where a good picture does not need them', () async {
      server.file = _file(width: 3840, height: 2160, bitrate: 60000000);

      final forecast = await ask(const CustomQuality(codec: 'hevc', lines: 720, most: 20000000));

      expect(forecast.size, lessThan(5000000 * _hour ~/ 8));
    });

    test('has the bytes that somebody allows where nobody knows how fast the picture moves', () async {
      final MediaSourceInfo(:json, :mediaStreams) = _file(width: 3840, height: 2160, bitrate: 60000000);
      server.file = MediaSourceInfo({
        ...json,
        'MediaStreams': [
          for (final stream in mediaStreams) {...stream.json}..remove('ReferenceFrameRate'),
        ],
      });

      final forecast = await ask(const CustomQuality(lines: 720, most: 3000000));

      expect(forecast.size, 3000000 * _hour ~/ 8);
    });

    test('has another codec where the owner of the server has switched that off', () async {
      server.switchedOff = {'av1', 'hevc'};

      final forecast = await ask(const CustomQuality(codec: 'av1', most: 3000000));

      expect(forecast.facts?.codec, 'h264');
      expect(forecast.gaps, {QualityGap.codecSwitchedOff});
    });

    test('has fewer lines than somebody allows where they need more bits', () async {
      final forecast = await ask(const CustomQuality(codec: 'h264', lines: 1080, most: 1500000));

      expect(forecast.facts?.width, 1280);
      expect(forecast.gaps, {QualityGap.fewerLines});
    });

    test('has fewer lines than the file also where nobody chose any', () async {
      final forecast = await sut.ask(item, server.file, quality: const Quality.upTo(1500000));

      expect(forecast.delivery, Delivery.converted);
      expect(forecast.gaps, {QualityGap.fewerLines});
    });

    test('has no more than the file has', () async {
      server.file = _file(width: 854, height: 480, bitrate: 1700000);

      final forecast = await ask(const CustomQuality(codec: 'hevc', lines: 1080, most: 3000000));

      expect(forecast.gaps, {QualityGap.fileIsSmaller, QualityGap.fileHasFewerBits});
    });

    test('has no codec that this device does not play', () async {
      final forecast = await ask(const CustomQuality(codec: 'vvc', lines: 720));

      expect(forecast.facts?.codec, 'h264');
      expect(forecast.gaps, {QualityGap.codecNotPlayed});
    });
  });

  group('the file as it is', () {
    test('is what comes when it has all of it', () async {
      final forecast = await ask(const CustomQuality(codec: 'h264', lines: 1080));

      expect(forecast.isAsItIs, isTrue);
      expect(forecast.facts, const StreamFacts(codec: 'h264', width: 1920, height: 1080, bitrate: 8000000));
      expect(forecast.size, server.file.size);
      expect(forecast.gaps, isEmpty);
      expect(server.lists, isEmpty);
    });

    test('is what comes of the best there is', () async {
      expect((await sut.ask(item, server.file, quality: Quality.best)).isAsItIs, isTrue);
    });

    test('is what comes for somebody whom the server converts nothing for', () async {
      policy = const UserPolicy({'EnableVideoPlaybackTranscoding': false});

      final forecast = await ask(const CustomQuality(codec: 'hevc'));

      expect(forecast.isAsItIs, isTrue);
      expect(forecast.gaps, {QualityGap.notAllowed});
      expect((await sut.ask(item, server.file, quality: const Quality.upTo(3000000))).gaps, {QualityGap.notAllowed});
      expect((await ask(const CustomQuality(codec: 'h264'))).gaps, isEmpty, reason: 'it has that');
      expect(server.requests, isEmpty);
    });

    test('is what comes when the server can make nothing of it', () async {
      server.hasAnswer = false;

      final forecast = await ask(const CustomQuality(codec: 'hevc'));

      expect(forecast.isAsItIs, isTrue);
      expect(forecast.gaps, {QualityGap.impossible});
    });

    test('only has other packaging when that is all it takes', () async {
      server
        ..canPlay = false
        ..file = _file(sound: 'dts');

      final forecast = await ask(const CustomQuality(codec: 'h264'));

      expect(forecast.delivery, Delivery.repackaged);
      expect(forecast.facts?.codec, 'h264');
      expect(forecast.size, server.file.size! - 200000 * _hour ~/ 8, reason: 'one of the sounds stays behind');
    });
  });

  test('says little of a channel, and does not have the server tune in', () async {
    server.file = _file(isChannel: true);

    final hevc = await ask(const CustomQuality(codec: 'hevc'));
    final av1 = await ask(const CustomQuality(codec: 'av1'));

    expect((hevc.delivery, hevc.facts?.codec, hevc.size), (Delivery.converted, 'hevc', null));
    expect(hevc.gaps, isEmpty);
    expect(av1.facts?.codec, isNull);
    expect(av1.gaps, {QualityGap.codecNotInChannels});
    expect(await sut.findSwitchedOff(item, server.file), isEmpty);
    expect(server.requests, isEmpty);
  });

  group('the switches of the owner', () {
    test('are known without rights to see them, also from a file that is in one of these codecs', () async {
      server
        ..switchedOff = {'hevc'}
        ..file = _file(codec: 'hevc');

      expect(await sut.findSwitchedOff(item, server.file), {'hevc'});
      expect(sut.listCodecs(server.file), ['h264', 'hevc', 'av1']);
      expect(sut.listCodecs(), ['h264', 'hevc', 'av1']);
    });

    test('are asked for once', () async {
      await sut.findSwitchedOff(item, server.file);
      await sut.findSwitchedOff(item, server.file);

      expect(server.lists, hasLength(2));
    });

    test('are known from any film where no title is meant', () async {
      server
        ..switchedOff = {'av1'}
        ..answers['GET /Items'] = {
          'Items': [
            {
              ...item.json,
              'MediaSources': [server.file.json],
            },
          ],
        };

      expect(await sut.findSwitchedOffAnywhere(), {'av1'});
      expect(server.requests.first.uri.queryParameters, containsPair('limit', '1'));
    });

    test('stay unknown where there is no film to ask about', () async {
      server.answers['GET /Items'] = {'Items': <Object?>[]};

      expect(await sut.findSwitchedOffAnywhere(), isEmpty);
      expect(server.lists, isEmpty);
    });

    test('mean nothing to somebody whom the server converts nothing for', () async {
      policy = const UserPolicy({'EnableVideoPlaybackTranscoding': false});

      expect(await sut.findSwitchedOff(item, server.file), isEmpty);
      expect(await sut.findSwitchedOffAnywhere(), isEmpty);
      expect(server.requests, isEmpty);
    });
  });

  group('the server', () {
    const custom = CustomQuality(codec: 'hevc', most: 3000000);

    test('is asked once for the same, and again for something else', () async {
      await ask(custom);
      await ask(custom);
      expect(server.requests, hasLength(1));

      await sut.ask(item, server.file, quality: const Quality.custom(custom), audioIndex: 2);
      await ask(const CustomQuality(codec: 'av1', most: 3000000));

      expect(server.requests, hasLength(3));
      expect((server.requests[1].body! as Map)['AudioStreamIndex'], 2);
    });

    test('is asked again after it was away', () async {
      final answer = server.answers['POST /Items/film/PlaybackInfo'];
      server.answers['POST /Items/film/PlaybackInfo'] = const ServerUnreachable('gone');
      await expectLater(ask(custom), throwsA(isA<ServerUnreachable>()));
      server.answers['POST /Items/film/PlaybackInfo'] = answer;

      expect((await ask(custom)).facts?.codec, 'hevc');
    });

    test('is asked once more when it trips over two questions at once', () async {
      server.failures.add(500);

      expect((await ask(custom)).facts?.codec, 'hevc');
      expect(server.lists, hasLength(2));
    });

    test('is left alone when it fails for good', () async {
      server.failures.addAll([500, 500]);

      await expectLater(ask(custom), throwsA(isA<RequestRejected>()));
      expect(server.lists, hasLength(2));
    });

    test('is not asked again for what it does not give', () async {
      server.failures.add(404);

      await expectLater(ask(custom), throwsA(isA<RequestRejected>()));
      expect(server.lists, hasLength(1));
    });

    test('counts as away when it says nothing for a while', () async {
      final timers = HeldTimers();
      server.hold = Completer();

      final asked = expectLater(timers.run(() => ask(custom)), throwsA(isA<ServerUnreachable>()));
      await timers.elapse(forecastLimit);

      await asked;
    });
  });

  group('the list of versions', () {
    for (final (name, line, facts) in const [
      (
        'an HDR film',
        'BANDWIDTH=9000,AVERAGE-BANDWIDTH=8000,VIDEO-RANGE=PQ,CODECS="hvc1.2.4.L150.B0,ec-3",RESOLUTION=3840x2160',
        StreamFacts(codec: 'hevc', width: 3840, height: 2160, bitrate: 9000),
      ),
      ('a song', 'BANDWIDTH=320000,CODECS="mp4a.40.2"', StreamFacts(codec: 'aac', bitrate: 320000)),
      ('something new', 'BANDWIDTH=1,CODECS="vvc1.1"', StreamFacts(bitrate: 1)),
    ]) {
      test('tells of $name', () => expect(StreamFacts.read('#EXTM3U\n#EXT-X-STREAM-INF:$line\nmain.m3u8'), facts));
    }

    test('tells nothing when there is none', () => expect(StreamFacts.read('#EXTM3U\n'), isNull));
  });
}
