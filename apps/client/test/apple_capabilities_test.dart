import 'package:client/platform/shared/apple_capabilities.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'harness.dart';

const _h264 = 'video/mp4; codecs="avc1.640033"';
const _hevc = 'video/mp4; codecs="hvc1.2.4.L153.B0"';
const _av1 = 'video/mp4; codecs="av01.0.12M.10"';

/// AVPlayer names all of these on every device, whatever chip is in there.
const _named = [
  _h264, _hevc, _av1, 'audio/mp4; codecs="mp4a.40.2"', 'audio/mp4; codecs="ac-3"', 'audio/mp4; codecs="ec-3"',
  'audio/mp4; codecs="alac"', 'audio/mp4; codecs="fLaC"', 'audio/mp4; codecs="Opus"', 'audio/mpeg', //
];

/// One that people have today, and the oldest one with iOS 15.
const _today = {
  'plays': _named,
  'chips': ['hevc', 'av1'],
  'hdr': ['DOVI', 'HDR10', 'HLG'],
};
const Map<String, List<String>> _oldest = {'plays': _named, 'chips': [], 'hdr': []};

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  VideoSupport? find(PlaybackCapabilities capabilities, String codec) =>
      capabilities.video.where((support) => support.codec == codec).firstOrNull;

  test('a device of today plays films in 4K and HDR, and has them repackaged as fMP4', () {
    final sut = readCapabilities(_today);

    expect(sut.video.map((support) => (support.codec, support.maxWidth, support.maxBitDepth)), [
      ('h264', 4096, 8),
      ('hevc', 4096, 10),
      ('av1', 4096, 10),
    ]);
    expect(sut.segmentFormat, SegmentFormat.fmp4);
    expect(sut.segmentVideoCodecs, ['h264', 'hevc', 'av1']);
    expect(sut.segmentAudioCodecs, ['aac', 'ac3', 'eac3', 'alac', 'flac', 'opus']);
    expect(sut.audioCodecs, containsAll(['mp3', 'pcm_s16le']));
    expect((sut.canSeekGrowing, sut.isReported), (true, true));
  });

  test('the oldest one keeps to what its chip decodes, whatever AVPlayer names', () {
    final sut = readCapabilities(_oldest);

    expect(sut.video.map((support) => (support.codec, support.maxWidth, support.maxLevel)), [('h264', 1920, 42)]);
    expect(sut.segmentVideoCodecs, ['h264']);
  });

  for (final (name, facts) in [('today', _today), ('the start', _oldest)]) {
    test('every codec of a device of $name takes videos that stand on their side', () {
      final sut = [...readCapabilities(facts).video, ...publishedCapabilities.video];

      expect(sut.map((support) => support.isUprightShown), everyElement(isTrue));
    });
  }

  test('a codec with a chip counts for nothing when AVPlayer does not know it', () {
    final sut = readCapabilities({
      ..._today,
      'plays': [_h264, _hevc],
    });

    expect(find(sut, 'av1'), isNull);
    expect(sut.segmentAudioCodecs, isEmpty);
  });

  test('sound that no device from Apple decodes is not among it', () {
    final sut = readCapabilities(_today);

    expect(sut.audioCodecs.toSet().intersection({'dts', 'truehd', 'mp2', 'vorbis', 'wmav2'}), isEmpty);
  });

  test('HDR is shown on every screen, but Dolby Vision alone only on one that knows it', () {
    for (final (facts, isDolbyVision) in [
      (_today, true),
      ({..._today, 'hdr': const <String>[]}, false),
    ]) {
      final sut = readCapabilities(facts);
      final ranges = find(sut, 'hevc')!.ranges;

      expect(ranges, containsAll([VideoRangeType.hdr10, VideoRangeType.hlg, VideoRangeType.doviWithHDR10]));
      expect(ranges.contains(VideoRangeType.dovi), isDolbyVision);
      expect(ranges, isNot(contains(VideoRangeType.doviWithEL)));
      expect(sut.hdr, facts['hdr']);
    }
  });

  test('what AVPlayer shows without a picture is converted, and so is what it leaves in halves', () {
    for (final support in readCapabilities(_today).video) {
      expect(support.isInterlacedShown, isFalse);
    }
    expect(find(publishedCapabilities, 'h264')!.isInterlacedShown, isFalse);
    expect(find(readCapabilities(_today), 'h264')!.profiles, isNot(contains('High 10')));
    expect(find(readCapabilities(_today), 'hevc')!.refusedTags, ['hev1', 'dvhe']);
  });

  group('AppleAbilities', () {
    tearDown(() => messenger.setMockMethodCallHandler(AppleAbilities.channel, null));

    test('asks again when another screen comes', () async {
      var facts = _today;
      Object? asked;
      messenger.setMockMethodCallHandler(AppleAbilities.channel, (call) async {
        asked = call.arguments;
        return facts;
      });
      final sut = await AppleAbilities.ask(MemoryLogger());
      expect(asked, containsAll(_named));
      expect(sut.capabilities.hdr, hasLength(3));

      facts = {..._today, 'hdr': const <String>[]};
      await messenger.handlePlatformMessage(
        AppleAbilities.channel.name,
        AppleAbilities.channel.codec.encodeMethodCall(const MethodCall('changed')),
        (_) {},
      );

      expect(sut.capabilities.hdr, isEmpty);
    });

    test('goes by what every device plays when iOS does not say', () async {
      final logger = MemoryLogger();
      messenger.setMockMethodCallHandler(AppleAbilities.channel, (_) async => throw PlatformException(code: 'failed'));

      final sut = await AppleAbilities.ask(logger);

      expect((sut.capabilities, sut.capabilities.isReported), (publishedCapabilities, false));
    });
  });
}
