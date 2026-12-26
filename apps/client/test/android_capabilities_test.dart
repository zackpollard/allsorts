import 'package:client/platform/android/android_capabilities.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'harness.dart';

const _dolbyVision = VideoRangeType.dovi;
const _hdr10 = VideoRangeType.hdr10;
const _hlg = VideoRangeType.hlg;

List<List<int>> _sizes({int uhd = 60, int fullHd = 60}) => [
  [7680, 4320, 0],
  [4096, 2160, uhd],
  [3840, 2160, uhd],
  [1920, 1080, fullHd],
  [1280, 720, 60],
  [720, 576, 60],
];

Map<String, Object?> _newDecoder(String type, {List<List<int>> profiles = const [], List<List<int>>? sizes}) => {
  'type': type,
  'name': 'c2.maker.$type',
  'isChip': true,
  'isUprightShown': false,
  'profiles': profiles,
  'sizes': sizes ?? _sizes(),
};

/// What a Philips TV of 2022 with Android 11 says, as far as it matters here.
Map<String, Object?> newPhilips() => {
  'video': [
    _newDecoder(
      'video/avc',
      profiles: [
        for (final profile in [1, 65536, 2, 8, 524288]) [profile, 131072],
      ],
      sizes: _sizes(uhd: 120, fullHd: 120),
    ),
    _newDecoder(
      'video/hevc',
      profiles: [
        for (final profile in [1, 2, 4096]) [profile, 8388608],
      ],
      sizes: _sizes(uhd: 120, fullHd: 120),
    ),
    _newDecoder(
      'video/av01',
      profiles: [
        for (final profile in [1, 2, 4096, 8192]) [profile, 8192],
      ],
    ),
    for (final profile in [32, 16, 256])
      _newDecoder(
        _dolby,
        profiles: [
          [profile, 256],
        ],
      ),
  ],
  'sound': ['audio/mp4a-latm', 'audio/ac3', 'audio/eac3', 'audio/vnd.dts', 'audio/mpeg', 'audio/flac', 'audio/opus'],
  'passedOn': {'audio/ac3': 6, 'audio/eac3': 8, 'audio/ac4': 8, 'audio/vnd.dts': 6},
  'hasCable': false,
  'hdr': [_dolbyVision, _hdr10, _hlg],
  'hasScreenRates': false,
};
const _dolby = 'video/dolby-vision';

void main() {
  VideoSupport? videoOf(Map<String, Object?> facts, String codec) =>
      readCapabilities(facts).video.where((support) => support.codec == codec).firstOrNull;

  test('says whether the screen has more than one rate', () {
    expect(readCapabilities(newPhilips()).hasScreenRates, isFalse);
    expect(readCapabilities({...newPhilips(), 'hasScreenRates': true}).hasScreenRates, isTrue);
  });

  group('a TV with Dolby Vision', () {
    test('plays 4K in every kind of HDR', () {
      final hevc = videoOf(newPhilips(), 'hevc')!;

      expect((hevc.maxWidth, hevc.maxHeight, hevc.maxBitDepth, hevc.maxLevel), (4096, 2160, 10, 183));
      expect(hevc.profiles, unorderedEquals(['Main', 'Main 10']));
      expect(hevc.ranges, unorderedEquals([VideoRangeType.sdr, _hdr10, VideoRangeType.hdr10Plus, _hlg]));
      expect(readCapabilities(newPhilips()).hdr, [_dolbyVision, _hdr10, _hlg]);
    });

    test('gets Dolby Vision as long as nobody packs it anew, as only the file says that it is one', () {
      final hevc = videoOf(newPhilips(), 'hevc')!;

      expect(hevc.rangesInFiles, containsAll([_dolbyVision, VideoRangeType.doviWithHDR10, VideoRangeType.doviWithHLG]));
    });

    test('gets no second layer of Dolby Vision, of which Media3 plays only the sound', () {
      final hevc = videoOf(newPhilips(), 'hevc')!;

      expect([...hevc.ranges, ...hevc.rangesInFiles], isNot(contains(VideoRangeType.doviWithEL)));
      expect([...hevc.ranges, ...hevc.rangesInFiles], isNot(contains(VideoRangeType.doviWithELHDR10Plus)));
    });

    test('gets no Dolby Vision in AV1 that has no other picture inside', () {
      final av1 = videoOf(newPhilips(), 'av1')!;

      expect(av1.rangesInFiles, allOf(contains(VideoRangeType.doviWithHDR10), isNot(contains(_dolbyVision))));
    });

    test('can have a video converted to AV1, which comes in fMP4', () {
      expect(readCapabilities(newPhilips()).listCodecs(), ['h264', 'hevc', 'av1']);
      expect(readCapabilities(newPhilips()).listCodecs(isLive: true), ['h264', 'hevc']);
      expect(readCapabilities(newPhilips()).segmentVideoCodecs, isNot(contains('av1')), reason: 'nobody else gets it');
    });

    test('has the server convert Dolby Vision alone where nothing decodes it', () {
      final facts = newPhilips();
      (facts['video']! as List<Object?>).removeWhere((decoder) => decoder.toString().contains('[32, 256]'));

      expect(videoOf(facts, 'hevc')!.rangesInFiles, isNot(contains(_dolbyVision)));
    });
  });

  test('a screen without HDR gets nothing but ordinary colours, so that the server converts the rest', () {
    final sut = readCapabilities({...newPhilips(), 'hdr': <String>[]});

    expect(
      {for (final support in sut.video) ...support.ranges.followedBy(support.rangesInFiles)},
      {VideoRangeType.sdr},
    );
    expect(sut.hdr, isEmpty);
    expect(videoOf({...newPhilips(), 'hdr': <String>[]}, 'hevc')!.maxBitDepth, 10);
  });

  test('takes videos that stand on their side where the decoder does', () {
    bool isShown({required bool byDecoder}) => videoOf({
      ...newPhilips(),
      'video': [
        {..._newDecoder('video/avc'), 'isUprightShown': byDecoder},
      ],
    }, 'h264')!.isUprightShown;

    expect(isShown(byDecoder: true), isTrue);
    expect(isShown(byDecoder: false), isFalse);
  });

  for (final (what, isChip, type, codec, isShown) in [
    ('a chip gets channels in halves as they are', true, 'video/avc', 'h264', true),
    ('a program does not make whole pictures of them, so that the server does', false, 'video/avc', 'h264', false),
    ('a program does it for the MPEG-2 of older channels', false, 'video/mpeg2', 'mpeg2video', true),
  ]) {
    test(what, () {
      final decoder = {..._newDecoder(type), 'isChip': isChip};

      expect(
        videoOf({
          ...newPhilips(),
          'video': [decoder],
        }, codec)!.isInterlacedShown,
        isShown,
      );
    });
  }

  test('reads the numbers of each codec by its own table', () {
    Map<String, Object?> facts(String type) => {
      ...newPhilips(),
      'video': [
        _newDecoder(
          type,
          profiles: [
            [4, 1],
          ],
        ),
      ],
    };

    expect(videoOf(facts('video/x-vnd.on2.vp9'), 'vp9')!.maxBitDepth, 10);
    expect(videoOf(facts('video/hevc'), 'hevc')!.maxBitDepth, 8);
    expect(videoOf(facts('video/avc'), 'h264')!.maxBitDepth, 8);
  });

  for (final (type, codec, android, level) in [
    ('video/avc', 'h264', 1, 10),
    ('video/avc', 'h264', 0x2000, 42),
    ('video/avc', 'h264', 0x10000, 52),
    ('video/hevc', 'hevc', 0x400, 120),
    ('video/hevc', 'hevc', 0x800, 120),
    ('video/hevc', 'hevc', 0x1000, 123),
    ('video/av01', 'av1', 0x2000, null),
    ('video/avc', 'h264', 0, null),
  ]) {
    test('knows level $android of $codec as $level', () {
      final facts = {
        ...newPhilips(),
        'video': [
          _newDecoder(
            type,
            profiles: [
              [1, android],
            ],
          ),
        ],
      };

      expect(videoOf(facts, codec)!.maxLevel, level);
    });
  }

  test('sends no size and no rate that the decoder has not said it can do', () {
    final sut = videoOf({
      ...newPhilips(),
      'video': [
        _newDecoder('video/hevc', sizes: _sizes(uhd: 30)),
        _newDecoder('video/x-vnd.on2.vp9', sizes: _sizes(uhd: 0)),
        _newDecoder('video/av01', sizes: _sizes(uhd: 0, fullHd: 0)..removeRange(4, 6)),
      ],
    }, 'hevc')!;
    expect(sut.rates, [(above: 0, perSecond: 60), (above: 1920, perSecond: 30)]);
  });

  test('takes the best of several decoders, and leaves out a codec that is too slow at any size', () {
    final facts = {
      ...newPhilips(),
      'video': [
        _newDecoder('video/x-vnd.on2.vp9', sizes: _sizes(uhd: 0)),
        _newDecoder('video/x-vnd.on2.vp9'),
        _newDecoder(
          'video/av01',
          sizes: const [
            [1920, 1080, 0],
            [720, 576, 0],
          ],
        ),
      ],
    };

    expect(videoOf(facts, 'vp9')!.maxWidth, 4096);
    expect(videoOf(facts, 'av1'), isNull);
  });

  group('sound', () {
    test('that only the loudspeakers of the TV take is decoded here', () {
      final sut = readCapabilities(newPhilips());

      expect(sut.passedOn, isEmpty);
      expect(sut.audioCodecs, containsAll(['aac', 'ac3', 'eac3', 'ac4', 'flac', 'opus', 'pcm_s16le']));
      expect(sut.surroundCodec, 'ac3');
      expect(sut.findMaxChannels('aac'), 8);
    });

    test('in DTS is left to the server until someone has heard it from a TV', () {
      expect(readCapabilities(newPhilips()).soundCodecs, isNot(contains('dts')));
    });

    test('that a receiver takes goes there, with as many channels as it says', () {
      final sut = readCapabilities({
        ...newPhilips(),
        'sound': ['audio/mp4a-latm'],
        'passedOn': {'audio/ac3': 6, 'audio/vnd.dts': 6, 'audio/true-hd': 8},
        'hasCable': true,
      });

      expect(sut.passedOn, {'ac3': 6, 'dts': 6, 'truehd': 8});
      expect(sut.audioCodecs, isNot(contains('ac3')));
      expect(sut.soundCodecs, containsAll(['ac3', 'dts', 'truehd']));
      expect(sut.findMaxChannels('dts'), 6);
      expect(sut.segmentAudioCodecs, ['aac', 'ac3']);
    });

    test('of a stick on a TV that takes nothing but stereo is converted to what it can play', () {
      final sut = readCapabilities({
        ...newPhilips(),
        'sound': ['audio/mp4a-latm', 'audio/mpeg'],
        'passedOn': <String, int>{},
        'hasCable': true,
      });

      expect(sut.surroundCodec, isNull);
      expect(sut.segmentAudioCodecs, ['aac', 'mp3']);
    });
  });

  test('has no use for M2TS, which Media3 does not read', () {
    expect(readCapabilities(newPhilips()).containers, isNot(contains('m2ts')));
    expect(publishedCapabilities.containers, isNot(contains('m2ts')));
  });

  group('the device is asked', () {
    const channel = MethodChannel('client/abilities');
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    void answer(Future<Object?> Function(MethodCall call)? handler) =>
        messenger.setMockMethodCallHandler(channel, handler);
    tearDown(() => answer(null));

    test('before it is known what to ask a server for', () async {
      answer((_) async => newPhilips());

      final sut = await AndroidAbilities.ask(MemoryLogger());

      expect(sut.capabilities.isReported, isTrue);
      expect(sut.capabilities.video.first.maxWidth, 4096);
    });

    test('and says so again when somebody connects a receiver', () async {
      answer((_) async => newPhilips());
      final sut = await AndroidAbilities.ask(MemoryLogger());

      final change = MethodCall('change', {...newPhilips(), 'hasCable': true});
      await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(change), (_) {});

      expect(sut.capabilities.passedOn['ac3'], 6);
    });

    test('and what every one of them has to play does when there is no answer', () async {
      answer((_) => throw PlatformException(code: 'failed'));
      final logger = MemoryLogger();

      final sut = await AndroidAbilities.ask(logger);

      expect(sut.capabilities, publishedCapabilities);
      expect(logger.errors, hasLength(1));
    });
  });
}
